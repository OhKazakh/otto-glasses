#!/usr/bin/env bun
// One-time setup: creates bridge/.env with a fresh pairing token and shim secret (never overwrites).
import { ENV_PATH, ensureEnvFile, loadConfig } from './shared/config'
import { tailscaleIPv4 } from './gateway/server'

const created = ensureEnvFile()
const cfg = loadConfig()
console.log(created ? `Created ${ENV_PATH}` : `${ENV_PATH} already exists (kept).`)
console.log(`Test page:  http://127.0.0.1:${cfg.port}`)
const ip = tailscaleIPv4()
console.log(ip ? `Phone URL:  ws://${ip}:${cfg.port}/ws` : 'Phone URL:  (Tailscale not up yet)')
console.log('Pairing token: see OTTO_TOKEN in the .env file. Enter it in the iPhone app; it is stored in the Keychain there.')
