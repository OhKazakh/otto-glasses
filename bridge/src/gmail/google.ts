// Google OAuth (installed-app flow with PKCE) and the few Gmail API calls Otto uses.
// The client ID/secret come from bridge/.env; the token lives in ~/.otto/gmail-token.json (0600).
import { existsSync, readFileSync, writeFileSync, rmSync } from 'fs'
import { homedir } from 'os'
import { join } from 'path'
import { ENV_PATH, parseEnvFile } from '../shared/config'

export const SCOPES = ['https://www.googleapis.com/auth/gmail.readonly', 'https://www.googleapis.com/auth/gmail.compose']
const TOKEN_URL = 'https://oauth2.googleapis.com/token'
const API = 'https://gmail.googleapis.com/gmail/v1/users/me'
const TIMEOUT_MS = 20_000

export interface GmailSettings {
  clientId: string
  clientSecret: string
  account: string // the one personal address this may use
  tokenPath: string
}

export function gmailSettings(): GmailSettings | { missing: string } {
  const env = { ...(existsSync(ENV_PATH) ? parseEnvFile(readFileSync(ENV_PATH, 'utf8')) : {}), ...process.env }
  for (const k of ['GMAIL_CLIENT_ID', 'GMAIL_CLIENT_SECRET', 'GMAIL_ACCOUNT']) {
    if (!env[k]) return { missing: k }
  }
  return {
    clientId: env.GMAIL_CLIENT_ID!,
    clientSecret: env.GMAIL_CLIENT_SECRET!,
    account: env.GMAIL_ACCOUNT!.toLowerCase(),
    tokenPath: env.OTTO_GMAIL_TOKEN ?? join(env.OTTO_STATE_DIR ?? join(homedir(), '.otto'), 'gmail-token.json'),
  }
}

interface Token {
  access_token: string
  refresh_token: string
  expires_at: number
  account: string
}

export class Gmail {
  private token: Token | null = null
  constructor(private s: GmailSettings) {
    if (existsSync(s.tokenPath)) this.token = JSON.parse(readFileSync(s.tokenPath, 'utf8'))
  }

  get signedIn(): boolean {
    return !!this.token && this.token.account === this.s.account
  }

  saveToken(t: Token) {
    this.token = t
    writeFileSync(this.s.tokenPath, JSON.stringify(t), { mode: 0o600 })
  }

  signOut() {
    this.token = null
    rmSync(this.s.tokenPath, { force: true })
  }

  private async accessToken(): Promise<string> {
    if (!this.token) throw new Error('Gmail is not signed in. Run: cd bridge && bun run gmail-login')
    if (this.token.account !== this.s.account) throw new Error('The Gmail token is for a different account than GMAIL_ACCOUNT.')
    if (Date.now() < this.token.expires_at - 60_000) return this.token.access_token
    const res = await fetch(TOKEN_URL, {
      signal: AbortSignal.timeout(TIMEOUT_MS),
      method: 'POST',
      headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
      body: new URLSearchParams({
        client_id: this.s.clientId,
        client_secret: this.s.clientSecret,
        refresh_token: this.token.refresh_token,
        grant_type: 'refresh_token',
      }),
    })
    if (!res.ok) throw new Error(`Gmail sign-in expired (${res.status}). Run: cd bridge && bun run gmail-login`)
    const j = (await res.json()) as { access_token: string; expires_in: number }
    this.saveToken({ ...this.token, access_token: j.access_token, expires_at: Date.now() + j.expires_in * 1000 })
    return j.access_token
  }

  async call<T>(path: string, init: RequestInit = {}): Promise<T> {
    const res = await fetch(`${API}${path}`, {
      signal: AbortSignal.timeout(TIMEOUT_MS),
      ...init,
      headers: { Authorization: `Bearer ${await this.accessToken()}`, 'Content-Type': 'application/json', ...(init.headers ?? {}) },
    })
    if (!res.ok) throw new Error(`Gmail ${res.status}: ${(await res.text()).slice(0, 200)}`)
    return (await res.json()) as T
  }
}

// ---------- sign-in (used by login.ts) ----------

export function authUrl(s: GmailSettings, redirect: string, challenge: string, state: string): string {
  const q = new URLSearchParams({
    client_id: s.clientId,
    redirect_uri: redirect,
    response_type: 'code',
    scope: SCOPES.join(' '),
    access_type: 'offline',
    prompt: 'consent select_account',
    login_hint: s.account,
    code_challenge: challenge,
    code_challenge_method: 'S256',
    state,
  })
  return `https://accounts.google.com/o/oauth2/v2/auth?${q}`
}

export async function exchangeCode(s: GmailSettings, code: string, redirect: string, verifier: string) {
  const res = await fetch(TOKEN_URL, {
    signal: AbortSignal.timeout(TIMEOUT_MS),
    method: 'POST',
    headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
    body: new URLSearchParams({
      client_id: s.clientId,
      client_secret: s.clientSecret,
      code,
      code_verifier: verifier,
      redirect_uri: redirect,
      grant_type: 'authorization_code',
    }),
  })
  if (!res.ok) throw new Error(`token exchange failed: ${res.status} ${(await res.text()).slice(0, 200)}`)
  return (await res.json()) as { access_token: string; refresh_token?: string; expires_in: number }
}
