#!/usr/bin/env bun
// One-time setup: creates bridge/.env with a fresh pairing token and shim secret (never overwrites).
import { ENV_PATH, ensureEnvFile, loadConfig } from './shared/config'

// The app needs the Mac's name: iOS blocks plain WebSockets to a bare 100.x address.
function tailscaleName(): string | null {
  try {
    const out = Bun.spawnSync(['tailscale', 'status', '--json'], { stderr: 'ignore' }).stdout.toString()
    return JSON.parse(out).Self?.DNSName?.replace(/\.$/, '') || null
  } catch {
    return null
  }
}

const created = ensureEnvFile()
const cfg = loadConfig()
console.log(created ? `Created ${ENV_PATH}` : `${ENV_PATH} already exists (kept).`)
console.log(`Test page:  http://127.0.0.1:${cfg.port}`)
console.log(`Mac name for the app:  ${tailscaleName() ?? '(not found; is Tailscale up? It ends in .ts.net)'}`)
console.log('Pairing token: see OTTO_TOKEN in the .env file. Enter it in the iPhone app; it is stored in the Keychain there.')
