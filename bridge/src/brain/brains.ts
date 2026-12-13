// Every brain that runs outside Claude Code, by its OTTO_BRAIN name.
import type { Config } from '../shared/config'
import { apiProvider } from './api'
import { APIS, safeUrl } from './apis'
import { codexProvider } from './codex'
import type { Provider } from './provider'

// Throws with what to fix.
export function makeBrain(cfg: Config): Provider {
  if (cfg.brain === 'codex') return codexProvider({ stateDir: cfg.stateDir, bin: process.env.OTTO_CODEX_BIN, model: cfg.model })
  const api = Object.hasOwn(APIS, cfg.brain) ? APIS[cfg.brain] : undefined
  if (!api) throw new Error(`Unknown OTTO_BRAIN '${cfg.brain}'. Pick one with: cd bridge && bun run brain`)
  const url = (api.ownUrl && cfg.apiUrl) || api.url
  const fix = 'Set it with: cd bridge && bun run brain'
  if (!safeUrl(url)) throw new Error(`${cfg.brain} needs an https address (http only on this Mac or your tailnet). ${fix}`)
  if (!cfg.model) throw new Error(`No model chosen for ${cfg.brain}. ${fix}`)
  if (!api.keyless && !cfg.apiKey) throw new Error(`No API key for ${cfg.brain}. ${fix}`)
  return apiProvider({ name: cfg.brain, url, model: cfg.model, key: cfg.apiKey })
}
