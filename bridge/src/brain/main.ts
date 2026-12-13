#!/usr/bin/env bun
// Runs a brain other than Claude Code (OTTO_BRAIN). scripts/start-brain.sh starts it in the same
// tmux session, so the "/clear" that daily-clear.sh types there (idle clear, 4:00, "delete
// everything") reaches it on stdin.
import { createInterface } from 'readline'
import { join } from 'path'
import { BRIDGE_DIR, loadConfig } from '../shared/config'
import { startAgent } from './agent'
import { makeBrain } from './brains'

const log = (m: string) => process.stderr.write(`[otto-brain ${new Date().toISOString()}] ${m}\n`)
const cfg = loadConfig()

let provider
try {
  provider = makeBrain(cfg)
  const problem = provider.check?.()
  if (problem) throw new Error(problem)
} catch (e) {
  console.error((e as Error).message)
  process.exit(1)
}
// start-brain.sh asks first, so a problem shows in its terminal and not inside tmux.
if (process.argv.includes('--check')) process.exit(0)

const agent = startAgent({
  url: process.env.OTTO_GATEWAY_URL ?? `ws://127.0.0.1:${cfg.port}/shim`,
  secret: cfg.shimSecret,
  provider,
  instructionsPath: join(BRIDGE_DIR, '..', 'brain', 'CLAUDE.md'),
  memoryDir: cfg.memoryDir,
  timeoutMs: cfg.brainTimeoutMs,
  log,
})

createInterface({ input: process.stdin }).on('line', (line) => {
  // daily-clear.sh presses Escape first, which lands at the start of the line here.
  if (line.replaceAll('\x1b', '').trim() === '/clear') agent.clear()
})
