#!/usr/bin/env bun
// One-time Gmail sign-in for Otto. Prints a link; open it in the browser where your PERSONAL
// Google account is signed in (not the work browser). Refuses any account but GMAIL_ACCOUNT.
import { createHash, randomBytes } from 'crypto'
import { Gmail, authUrl, exchangeCode, gmailSettings } from './google'

const s = gmailSettings()
if ('missing' in s) {
  console.error(`Set ${s.missing} in bridge/.env first (see docs/email.md).`)
  process.exit(1)
}
if (process.argv.includes('--sign-out')) {
  new Gmail(s).signOut()
  console.log('Signed out: the Gmail token is deleted.')
  process.exit(0)
}

const verifier = randomBytes(32).toString('base64url')
const challenge = createHash('sha256').update(verifier).digest('base64url')
const state = randomBytes(16).toString('hex')

let done: (ok: boolean) => void
const finished = new Promise<boolean>((r) => (done = r))

const server = Bun.serve({
  hostname: '127.0.0.1',
  port: 0,
  async fetch(req) {
    const url = new URL(req.url)
    if (url.pathname !== '/callback') return new Response('not found', { status: 404 })
    if (url.searchParams.get('state') !== state) return new Response('state mismatch', { status: 400 })
    const code = url.searchParams.get('code')
    if (!code) {
      done(false)
      return new Response(`Sign-in cancelled: ${url.searchParams.get('error') ?? 'no code'}`)
    }
    try {
      const t = await exchangeCode(s, code, redirect, verifier)
      if (!t.refresh_token) throw new Error('Google sent no refresh token; remove Otto at myaccount.google.com/permissions and try again.')
      const profile = (await (
        await fetch('https://gmail.googleapis.com/gmail/v1/users/me/profile', { headers: { Authorization: `Bearer ${t.access_token}` } })
      ).json()) as { emailAddress?: string }
      const email = profile.emailAddress?.toLowerCase()
      if (email !== s.account) {
        await fetch(`https://oauth2.googleapis.com/revoke?token=${t.refresh_token}`, { method: 'POST' })
        done(false)
        return new Response(`That was ${email ?? 'an unknown account'}, not ${s.account}. Nothing was saved and access was revoked.`)
      }
      new Gmail(s).saveToken({ access_token: t.access_token, refresh_token: t.refresh_token, expires_at: Date.now() + t.expires_in * 1000, account: email })
      done(true)
      return new Response(`Otto can now read and draft mail for ${email}. You can close this tab.`)
    } catch (e) {
      done(false)
      return new Response(`Sign-in failed: ${(e as Error).message}`, { status: 500 })
    }
  },
})
const redirect = `http://127.0.0.1:${server.port}/callback`

console.log(`\nSign in with ${s.account} (your personal account). Open this link in that browser:\n\n${authUrl(s, redirect, challenge, state)}\n`)
console.log('Waiting for Google… (Ctrl-C to cancel)')
const ok = await Promise.race([finished, Bun.sleep(5 * 60_000).then(() => false)])
server.stop(true)
console.log(ok ? `Done. Token saved for ${s.account}.` : 'Not signed in.')
process.exit(ok ? 0 : 1)
