#!/usr/bin/env bun
// `bun run brain`: pick the account or API that answers, and save it in bridge/.env.
// The key you paste stays on this Mac and isn't shown.
import { existsSync, readFileSync } from 'fs'
import { createInterface } from 'readline'
import { Writable } from 'stream'
import { ENV_PATH, ensureEnvFile, parseEnvFile } from '../shared/config'
import { APIS, apiHeaders, safeUrl } from './apis'
import { setEnv } from './env-file'

export interface Terminal {
  ask(question: string): Promise<string>
  secret(question: string): Promise<string>
  print(line: string): void
}

const SIGN_INS: Record<string, string> = {
  claude: 'Claude account, through Claude Code (default, fullest features)',
  codex: 'ChatGPT account, through the Codex CLI',
}
const NAMES = [...Object.keys(SIGN_INS), ...Object.keys(APIS)]
const SHOWN = 40

async function listModels(name: string, url: string, key?: string): Promise<string[]> {
  try {
    const res = await fetch(`${url.replace(/\/+$/, '')}/models`, { headers: apiHeaders(name, key), redirect: 'error', signal: AbortSignal.timeout(15_000) })
    if (!res.ok) return []
    const data = ((await res.json()) as any)?.data
    return Array.isArray(data) ? data.map((m) => String(m?.id ?? '').replace(/^models\//, '')).filter(Boolean).sort() : []
  } catch {
    return []
  }
}

async function pickModel(t: Terminal, all: string[], current?: string): Promise<string> {
  let list = all
  for (;;) {
    list.slice(0, SHOWN).forEach((m, i) => t.print(`  ${i + 1}. ${m}`))
    if (list.length > SHOWN) t.print(`  ... ${list.length - SHOWN} more: type part of a name to narrow the list`)
    const answer = (await t.ask(all.length ? `Model (number or name${current ? `, Enter for ${current}` : ''}): ` : `Model name${current ? ` (Enter for ${current})` : ''}: `)).trim()
    if (!answer && current) return current
    if (/^\d+$/.test(answer) && list[Number(answer) - 1]) return list[Number(answer) - 1]!
    if (!answer) continue
    if (!all.length || all.includes(answer)) return answer
    const narrowed = all.filter((m) => m.toLowerCase().includes(answer.toLowerCase()))
    if (!narrowed.length) return answer // a name the list doesn't have
    list = narrowed
  }
}

export async function choose(t: Terminal, envPath: string): Promise<void> {
  const env = parseEnvFile(readFileSync(envPath, 'utf8'))
  const now = env.OTTO_BRAIN || 'claude'
  t.print('Who should answer your questions?\n')
  NAMES.forEach((n, i) => t.print(`  ${String(i + 1).padStart(2)}. ${SIGN_INS[n] ?? APIS[n]!.label}${n === now ? '   <- now' : ''}`))
  let name: string | undefined
  while (!name) {
    const answer = (await t.ask('\nNumber (Enter keeps the current one): ')).trim().toLowerCase()
    name = !answer ? now : /^\d+$/.test(answer) ? NAMES[Number(answer) - 1] : NAMES.find((n) => n === answer)
  }

  const upper = name.toUpperCase()
  const values: Record<string, string> = { OTTO_BRAIN: name }
  const api = APIS[name]
  if (api) {
    let url = api.url
    if (api.ownUrl) {
      const old = env[`OTTO_URL_${upper}`] || api.url
      do {
        url = (await t.ask(`API address${old ? ` (Enter for ${old})` : ' (ending in /v1)'}: `)).trim() || old
        if (!safeUrl(url)) t.print('Use an https address (http only on this Mac or your tailnet).')
      } while (!safeUrl(url))
      values[`OTTO_URL_${upper}`] = url
    }
    // A saved key is only reused for the address it was given for.
    let key = url === (env[`OTTO_URL_${upper}`] || api.url) ? env[`OTTO_KEY_${upper}`] : undefined
    const hint = key ? ' (Enter keeps the saved one)' : api.keyless ? ' (Enter if none)' : ''
    do {
      key = (await t.secret(`API key${hint}, typing stays hidden: `)).trim() || key
    } while (!key && !api.keyless)
    values[`OTTO_KEY_${upper}`] = key ?? ''
    const models = await listModels(name, url, key)
    if (!models.length) t.print("Couldn't get the list of models (check the key), so type the name.")
    else t.print('\nPick one that can read images, or photo questions will fail:')
    values[`OTTO_MODEL_${upper}`] = await pickModel(t, models, env[`OTTO_MODEL_${upper}`])
  }

  setEnv(envPath, values)
  t.print(`\nSaved: ${name}${values[`OTTO_MODEL_${upper}`] ? `, ${values[`OTTO_MODEL_${upper}`]}` : ''}.`)
  if (name === 'codex') t.print('start-brain.sh will tell you how to sign in if you have not yet.')
  t.print('Now run: scripts/stop-brain.sh; scripts/start-brain.sh')
}

function terminal(): Terminal & { close(): void } {
  let hidden = false
  const out = new Writable({
    write(chunk, _enc, done) {
      if (!hidden) process.stdout.write(chunk)
      done()
    },
  })
  const rl = createInterface({ input: process.stdin, output: out, terminal: process.stdin.isTTY })
  const ask = (q: string) => new Promise<string>((resolve) => rl.question(q, resolve))
  return {
    ask,
    async secret(q) {
      const answer = ask(q) // the question is written before muting
      hidden = true
      try {
        return await answer
      } finally {
        hidden = false
        process.stdout.write('\n')
      }
    },
    print: (line) => console.log(line),
    close: () => rl.close(),
  }
}

if (import.meta.main) {
  if (!existsSync(ENV_PATH)) ensureEnvFile()
  const t = terminal()
  await choose(t, ENV_PATH)
  t.close()
}
