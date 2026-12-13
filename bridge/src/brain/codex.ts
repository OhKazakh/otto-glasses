// OpenAI's Codex CLI as the brain, signed in with a ChatGPT plan. One `codex exec` run per question,
// resuming the same thread. It gets no shell, no file tools and no connectors, in a read-only
// sandbox. `codex exec` turns down every approval request, so nothing can be approved by accident.
import { mkdirSync, readdirSync, rmSync, writeFileSync } from 'fs'
import { join } from 'path'
import { parseJson } from '../shared/protocol'
import { TurnTimeout, type Provider, type Turn, type TurnResult } from './provider'

const SETTINGS = [
  'web_search="cached"', // OpenAI's index only: nothing goes out to the live web
  'history.persistence="none"',
  'project_doc_max_bytes=0',
  'features.shell_tool=false',
  'features.view_image=false',
  'features.apps=false',
  'features.plugins=false',
  'features.hooks=false',
  'features.multi_agent=false',
]

export function codexArgs(turn: Turn, o: { schemaPath: string; model?: string }): string[] {
  return [
    'exec',
    '--json',
    // Must stay before `resume`.
    '--sandbox', 'read-only',
    '--skip-git-repo-check',
    '--ignore-user-config',
    '--ignore-rules',
    '--output-schema', o.schemaPath,
    ...[...SETTINGS, `developer_instructions=${JSON.stringify(turn.instructions)}`].flatMap((s) => ['-c', s]),
    ...(o.model ? ['--model', o.model] : []),
    ...(turn.session ? ['resume', turn.session] : []),
    // With "=", so the flag can't swallow the "-" after it.
    ...(turn.image ? [`--image=${turn.image}`] : []),
    '-', // prompt on stdin
  ]
}

// The thread id and the last message from `codex exec --json` output.
export function readEvents(stdout: string): { session: string | null; text: string | null; error: string | null } {
  let session: string | null = null
  let text: string | null = null
  let error: string | null = null
  for (const line of stdout.split('\n')) {
    const e = parseJson(line) as any
    if (!e || typeof e !== 'object') continue
    if (e.type === 'thread.started') session = String(e.thread_id)
    else if (e.type === 'item.completed' && e.item?.type === 'agent_message') text = String(e.item.text)
    else if (e.type === 'turn.failed') error = String(e.error?.message ?? 'turn failed')
  }
  return { session, text, error }
}

// Codex gets its own home (sign-in, sessions), apart from any Codex you use yourself.
export function codexProvider(o: { stateDir: string; bin?: string; model?: string }): Provider {
  const home = join(o.stateDir, 'codex-home')
  const workspace = join(o.stateDir, 'codex-workspace') // stays empty
  const schemaPath = join(home, 'reply-schema.json')
  mkdirSync(home, { recursive: true, mode: 0o700 })
  mkdirSync(workspace, { recursive: true, mode: 0o700 })

  // The ChatGPT sign-in only: no API keys, and none of Otto's secrets.
  const env = Object.fromEntries(
    Object.entries(process.env).filter(([k]) => !/^(OPENAI_API_KEY|CODEX_API_KEY|OTTO_(TOKEN|SHIM_SECRET|KEY_\w+))$/.test(k)),
  )

  return {
    check(): string | null {
      const bin = o.bin ?? 'codex'
      if (!Bun.which(bin)) return 'codex CLI not found on PATH. See the README: Choose the brain.'
      const status = Bun.spawnSync([bin, 'login', 'status'], { env: { ...env, CODEX_HOME: home }, stdout: 'ignore', stderr: 'ignore' })
      return status.exitCode === 0 ? null : `Codex isn't signed in for Otto yet. Sign in with your ChatGPT account:\n  CODEX_HOME='${home}' codex login`
    },

    async run(turn: Turn): Promise<TurnResult> {
      writeFileSync(schemaPath, JSON.stringify(turn.schema), { mode: 0o600 })
      const proc = Bun.spawn([o.bin ?? 'codex', ...codexArgs(turn, { schemaPath, model: o.model })], {
        cwd: workspace,
        env: { ...env, CODEX_HOME: home },
        stdin: Buffer.from(turn.prompt),
        stdout: 'pipe',
        stderr: 'pipe',
      })
      let timer: ReturnType<typeof setTimeout> | undefined
      const timeout = new Promise<never>((_, reject) => {
        timer = setTimeout(() => {
          proc.kill() // lets an npm-installed wrapper pass it on
          setTimeout(() => proc.kill('SIGKILL'), 2_000).unref()
          reject(new TurnTimeout())
        }, turn.timeoutMs)
      })
      try {
        const [stdout, stderr, code] = await Promise.race([
          Promise.all([new Response(proc.stdout).text(), new Response(proc.stderr).text(), proc.exited]),
          timeout,
        ])
        const { session, text, error } = readEvents(stdout)
        if (code !== 0 || error || text === null) {
          throw new Error(`codex exit ${code}: ${error ?? stderr.trim().slice(-400)}`)
        }
        return { text, session: session ?? turn.session }
      } finally {
        clearTimeout(timer)
      }
    },

    forget(): void {
      // Session files, databases and logs can all hold questions, memory and photos:
      // everything goes but the sign-in.
      for (const name of readdirSync(home)) {
        if (name !== 'auth.json' && name !== 'installation_id') rmSync(join(home, name), { recursive: true, force: true })
      }
    },
  }
}
