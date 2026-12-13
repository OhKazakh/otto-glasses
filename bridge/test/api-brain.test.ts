// The API brain against a local stand-in for an OpenAI-compatible API, and the `bun run brain` chooser.
import { afterAll, beforeAll, expect, test } from 'bun:test'
import { readFileSync, statSync, writeFileSync } from 'fs'
import { join } from 'path'
import { startAgent } from '../src/brain/agent'
import { safeUrl } from '../src/brain/apis'
import { makeBrain } from '../src/brain/brains'
import { choose, type Terminal } from '../src/brain/choose'
import { startGateway, type Gateway } from '../src/gateway/server'
import { loadConfig } from '../src/shared/config'
import { JPEG_B64, SHIM_SECRET, TOKEN, WsClient, ask, tempState, testConfig } from './helpers'

const seen: { body: any; auth: string | null }[] = []
let refuseSchema = false
let fail = false
const fake = Bun.serve({
  port: 0,
  hostname: '127.0.0.1',
  async fetch(req) {
    const path = new URL(req.url).pathname
    if (path === '/v1/models') return Response.json({ data: [{ id: 'models/b-vision' }, { id: 'a-text' }] })
    const body = (await req.json()) as any
    seen.push({ body, auth: req.headers.get('authorization') })
    if (fail) return new Response('bad key sk-secret-123', { status: 401 })
    if (refuseSchema && body.response_format) return new Response('unsupported', { status: 400 })
    const answer = { speak: `Answer ${seen.length}.`, lang: 'en', card: null, actions: [], memory: [] }
    return Response.json({ choices: [{ message: { content: JSON.stringify(answer) } }] })
  },
})
const URL_V1 = `http://127.0.0.1:${fake.port}/v1`

let gw: Gateway
let phone: WsClient
const logs: string[] = []
let agent: ReturnType<typeof startAgent>

beforeAll(async () => {
  const state = tempState()
  writeFileSync(join(state, 'brain.md'), 'Be Otto.')
  gw = startGateway(testConfig(state), { quiet: true, tailscale: false, clearBrain: false })
  agent = startAgent({
    url: `ws://127.0.0.1:${gw.port}/shim`,
    secret: SHIM_SECRET,
    provider: makeBrain({ ...testConfig(state), brain: 'custom', apiUrl: URL_V1, apiKey: 'sk-secret-123', model: 'm1' }),
    instructionsPath: join(state, 'brain.md'),
    memoryDir: join(state, 'memory'),
    timeoutMs: 3_000,
    log: (m) => logs.push(m),
  })
  phone = new WsClient(`ws://127.0.0.1:${gw.port}/ws`)
  await phone.opened
  phone.send({ type: 'hello', token: TOKEN, device: 'test' })
  await phone.waitFor((m) => (m.type === 'hello_ok' && m.brain === 'up') || (m.type === 'brain' && m.state === 'up'))
})

afterAll(() => {
  phone.close()
  gw.stop()
  fake.stop(true)
})

async function say(id: string, extra: Record<string, unknown> = {}) {
  phone.send(ask(id, extra))
  return phone.waitFor((m) => m.type === 'reply' && m.id === id)
}
const photo = { image: { mime: 'image/jpeg', data: JPEG_B64, w: 1, h: 1 } }
const parts = (messages: any[]) => messages.flatMap((m) => (Array.isArray(m.content) ? m.content : []))

test('sends key, model, photo, schema and memory, then keeps the recent turns', async () => {
  expect((await say('p1', photo)).speak).toBe('Answer 1.')
  const first = seen[0]!
  expect(first.auth).toBe('Bearer sk-secret-123')
  expect(first.body.model).toBe('m1')
  expect(first.body.tools).toBeUndefined()
  expect(first.body.response_format.type).toBe('json_schema')
  expect(first.body.messages[0].content).toContain('[memory]')
  expect(first.body.messages[0].content).toContain('no web search')
  expect(parts(first.body.messages).filter((p) => p.type === 'image_url')).toHaveLength(1)

  await say('p2')
  expect(seen[1]!.body.messages.map((m: any) => m.role)).toEqual(['system', 'user', 'assistant', 'user'])
  await say('p3', photo)
  expect(parts(seen[2]!.body.messages).filter((p) => p.type === 'image_url')).toHaveLength(1) // only the new one
})

test('works with an API that refuses the schema', async () => {
  refuseSchema = true
  expect((await say('p4')).speak).toStartWith('Answer')
  const before = seen.length
  await say('p5')
  expect(seen.length).toBe(before + 1) // it learned not to send it
  refuseSchema = false
})

test('apologises on an error, without logging the key', async () => {
  fail = true
  expect((await say('p6')).speak).toBe("Sorry, I couldn't get an answer.")
  fail = false
  expect(logs.join('\n')).toContain('401')
  expect(logs.join('\n')).not.toContain('sk-secret-123')
})

test('clearing drops the conversation', async () => {
  agent.clear()
  await say('p7')
  expect(seen.at(-1)!.body.messages).toHaveLength(2)
})

test('refuses unsafe or half-set brains', () => {
  const cfg = { ...testConfig(), model: 'm', apiKey: 'k' }
  expect(safeUrl('http://example.com/v1')).toBe(false)
  expect(safeUrl('http://100.70.1.2:11434/v1')).toBe(true)
  expect(() => makeBrain({ ...cfg, brain: 'nope' })).toThrow('Unknown')
  expect(() => makeBrain({ ...cfg, brain: 'toString' })).toThrow('Unknown')
  expect(() => makeBrain({ ...cfg, brain: 'custom', apiUrl: 'http://example.com/v1' })).toThrow('https')
  expect(() => makeBrain({ ...cfg, brain: 'openai', apiKey: undefined })).toThrow('No API key')
  expect(() => makeBrain({ ...cfg, brain: 'openai', model: undefined })).toThrow('No model')
  expect(() => makeBrain({ ...cfg, brain: 'ollama', apiKey: undefined })).not.toThrow()
})

test('each brain has its own key and model', () => {
  const before = { ...process.env }
  Object.assign(process.env, { OTTO_TOKEN: TOKEN, OTTO_SHIM_SECRET: SHIM_SECRET, OTTO_STATE_DIR: tempState(), OTTO_BRAIN: 'groq', OTTO_KEY_OPENAI: 'k-openai', OTTO_KEY_GROQ: 'k-groq', OTTO_MODEL_GROQ: 'g1', OTTO_MODEL: '' })
  try {
    expect(loadConfig()).toMatchObject({ brain: 'groq', apiKey: 'k-groq', model: 'g1' })
  } finally {
    for (const k of Object.keys(process.env)) if (!(k in before)) delete process.env[k]
    Object.assign(process.env, before)
  }
})

function scripted(answers: string[]): Terminal & { out: string[] } {
  const out: string[] = []
  const next = async () => {
    if (!answers.length) throw new Error(`no answer left after: ${out.at(-1)}`)
    return answers.shift()!
  }
  return { out, ask: next, secret: next, print: (l) => out.push(l) }
}

test('the chooser saves a brain, its key and a model from the account', async () => {
  const env = join(tempState(), '.env')
  writeFileSync(env, `OTTO_TOKEN=${TOKEN}\nOTTO_BRAIN=claude\n`)
  const t = scripted(['custom', URL_V1, 'sk-new', 'vision', '1'])
  await choose(t, env)
  const saved = readFileSync(env, 'utf8')
  expect(saved).toContain(`OTTO_TOKEN=${TOKEN}\nOTTO_BRAIN=custom\nOTTO_URL_CUSTOM=${URL_V1}\nOTTO_KEY_CUSTOM=sk-new\nOTTO_MODEL_CUSTOM=b-vision\n`)
  expect(statSync(env).mode & 0o777).toBe(0o600)
  expect(t.out.join('\n')).not.toContain('sk-new')

  await choose(scripted(['', '', '', '']), env) // Enter keeps everything
  expect(readFileSync(env, 'utf8')).toBe(saved)

  await choose(scripted(['custom', 'http://127.0.0.1:1/v1', '', 'm2']), env) // new address: old key not sent
  expect(readFileSync(env, 'utf8')).toContain('OTTO_KEY_CUSTOM=\n')

  await choose(scripted(['1']), env)
  expect(readFileSync(env, 'utf8')).toContain('OTTO_BRAIN=claude')
})
