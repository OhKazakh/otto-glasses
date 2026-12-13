// Config shared by the gateway and the channel shim. Secrets live in bridge/.env (gitignored).
// The shim is started by Claude Code from brain/, so .env is found relative to this file, not cwd.
import { existsSync, readFileSync, writeFileSync, mkdirSync, chmodSync } from 'fs'
import { homedir } from 'os'
import { join } from 'path'
import { randomBytes } from 'crypto'

export const BRIDGE_DIR = join(import.meta.dir, '..', '..')
export const ENV_PATH = process.env.OTTO_ENV_FILE ?? join(BRIDGE_DIR, '.env')

export interface Config {
  token: string // phone pairing token
  shimSecret: string // local secret between gateway and shim
  port: number
  bindTailscale: boolean
  stateDir: string // inbox and logs; outside the repo
  memoryDir: string // the brain's memory files (brain/memory)
  inboxTtlMs: number
  queueMax: number
  queueTtlMs: number
  idleClearMs: number // clear the brain's context after this long without questions (0 = never)
  brain: string // 'claude' (Claude Code and its channel), or another brain from src/brain/main.ts
  brainTimeoutMs: number // other brains: give up on one question after this long
  // The chosen brain's own settings, so one provider's key is never sent to another.
  model?: string // OTTO_MODEL, else OTTO_MODEL_<NAME>
  apiKey?: string // OTTO_KEY_<NAME>
  apiUrl?: string // OTTO_URL_<NAME>
}

export function parseEnvFile(text: string): Record<string, string> {
  const out: Record<string, string> = {}
  for (const line of text.split('\n')) {
    const m = /^\s*([A-Z0-9_]+)\s*=\s*(.*?)\s*$/.exec(line)
    if (!m || line.trimStart().startsWith('#')) continue
    out[m[1]!] = m[2]!.replace(/^(['"])(.*)\1$/, '$2')
  }
  return out
}

export function newSecret(): string {
  return randomBytes(24).toString('base64url')
}

// Creates bridge/.env with fresh secrets if it doesn't exist. Never overwrites.
export function ensureEnvFile(path = ENV_PATH): boolean {
  if (existsSync(path)) return false
  const body = [
    '# Otto bridge secrets. Never commit this file.',
    `OTTO_TOKEN=${newSecret()}`,
    `OTTO_SHIM_SECRET=${newSecret()}`,
    'OTTO_PORT=8790',
    'OTTO_BIND_TAILSCALE=1',
    '',
  ].join('\n')
  writeFileSync(path, body, { mode: 0o600 })
  chmodSync(path, 0o600)
  return true
}

export function loadConfig(overrides: Partial<Config> = {}): Config {
  const file = existsSync(ENV_PATH) ? parseEnvFile(readFileSync(ENV_PATH, 'utf8')) : {}
  const env = { ...file, ...process.env } as Record<string, string | undefined>
  const stateDir = env.OTTO_STATE_DIR ?? join(homedir(), '.otto')
  const brain = (env.OTTO_BRAIN || 'claude').toLowerCase()
  const own = (prefix: string) => env[`${prefix}_${brain.toUpperCase().replace(/[^A-Z0-9]/g, '_')}`] || undefined
  const cfg: Config = {
    token: env.OTTO_TOKEN ?? '',
    shimSecret: env.OTTO_SHIM_SECRET ?? '',
    port: Number(env.OTTO_PORT ?? 8790),
    bindTailscale: (env.OTTO_BIND_TAILSCALE ?? '1') !== '0',
    stateDir,
    memoryDir: env.OTTO_MEMORY_DIR ?? join(import.meta.dir, '..', '..', '..', 'brain', 'memory'),
    inboxTtlMs: 10 * 60_000,
    queueMax: 20,
    queueTtlMs: 15 * 60_000,
    idleClearMs: Number(env.OTTO_IDLE_CLEAR_MIN ?? 60) * 60_000,
    brain,
    model: env.OTTO_MODEL || own('OTTO_MODEL'),
    apiKey: own('OTTO_KEY'),
    apiUrl: own('OTTO_URL'),
    brainTimeoutMs: Number(env.OTTO_BRAIN_TIMEOUT_S || 90) * 1000,
    ...overrides,
  }
  if (cfg.token.length < 16) throw new Error(`OTTO_TOKEN missing or too short. Run: bun run init (writes ${ENV_PATH})`)
  if (cfg.shimSecret.length < 16) throw new Error('OTTO_SHIM_SECRET missing or too short. Run: bun run init')
  mkdirSync(join(cfg.stateDir, 'inbox'), { recursive: true, mode: 0o700 })
  mkdirSync(join(cfg.stateDir, 'logs'), { recursive: true, mode: 0o700 })
  return cfg
}
