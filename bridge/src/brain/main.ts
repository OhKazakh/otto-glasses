#!/usr/bin/env bun
// Runs a brain other than Claude Code (OTTO_BRAIN). scripts/start-brain.sh starts it in the same
// tmux session, so the "/clear" that daily-clear.sh types there (idle clear, 4:00, "delete
// everything") reaches it on stdin.
import { createInterface } from 'readline'
import { join } from 'path'
import { BRIDGE_DIR, loadConfig, type Config } from '../shared/config'
import { startAgent } from './agent'
import { codexProvider } from './codex'
import type { Provider } from './provider'

const PROVIDERS: Record<string, (cfg: Config) => Provider> = {
  codex: (cfg) => codexProvider({ stateDir: cfg.stateDir, bin: process.env.OTTO_CODEX_BIN, model: process.env.OTTO_MODEL || undefined }),
}

const log = (m: string) => process.stderr.write(`[otto-brain ${new Date().toISOString()}] ${m}\n`)
const cfg = loadConfig()
const make = PROVIDERS[cfg.brain]
if (!make) {
  log(`OTTO_BRAIN=${cfg.brain} is not run by this file (it runs: ${Object.keys(PROVIDERS).join(', ')}). Use scripts/start-brain.sh.`)
  process.exit(1)
}

const agent = startAgent({
  url: process.env.OTTO_GATEWAY_URL ?? `ws://127.0.0.1:${cfg.port}/shim`,
  secret: cfg.shimSecret,
  provider: make(cfg),
  instructionsPath: join(BRIDGE_DIR, '..', 'brain', 'CLAUDE.md'),
  memoryDir: cfg.memoryDir,
  timeoutMs: cfg.brainTimeoutMs,
  log,
})

createInterface({ input: process.stdin }).on('line', (line) => {
  if (line.trim() === '/clear') agent.clear()
})
