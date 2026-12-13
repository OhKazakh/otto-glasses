// Drives the real shim the way Claude Code does: spawned over stdio, talking MCP.
import { afterAll, beforeAll, expect, test } from 'bun:test'
import { join } from 'path'
import { Client } from '@modelcontextprotocol/sdk/client/index.js'
import { StdioClientTransport } from '@modelcontextprotocol/sdk/client/stdio.js'
import { startGateway, type Gateway } from '../src/gateway/server'
import { TOKEN, WsClient, ask, tempState, testConfig, writeEnv } from './helpers'

let gw: Gateway
let client: Client
let phone: WsClient
const notes: { method: string; params: any }[] = []

async function waitNote(method: string, ms = 3000) {
  const t0 = Date.now()
  while (Date.now() - t0 < ms) {
    const hit = notes.find((n) => n.method === method)
    if (hit) {
      notes.splice(notes.indexOf(hit), 1)
      return hit
    }
    await Bun.sleep(10)
  }
  throw new Error(`no ${method} notification`)
}

beforeAll(async () => {
  const state = tempState()
  gw = startGateway(testConfig(state), { quiet: true, tailscale: false })
  const envFile = writeEnv(state, gw.port)

  client = new Client({ name: 'fake-claude-code', version: '0.0.0' })
  client.fallbackNotificationHandler = async (n) => {
    notes.push({ method: n.method, params: n.params })
  }
  await client.connect(
    new StdioClientTransport({
      command: process.execPath,
      args: [join(import.meta.dir, '..', 'src', 'channel', 'shim.ts')],
      // bun test auto-loads bridge/.env into process.env; pass only the test's OTTO_* values down
      env: { ...Object.fromEntries(Object.entries(process.env).filter(([k]) => !k.startsWith('OTTO_'))), OTTO_ENV_FILE: envFile } as Record<string, string>,
      cwd: state, // Bun auto-loads .env from cwd; keep the real bridge/.env out of the test

      stderr: 'ignore',
    }),
  )

  phone = new WsClient(`ws://127.0.0.1:${gw.port}/ws`)
  await phone.opened
  phone.send({ type: 'hello', token: TOKEN, device: 'test' })
  await phone.waitFor((m) => m.type === 'hello_ok')
  const t0 = Date.now()
  while (!gw.hub.brainUp && Date.now() - t0 < 3000) await Bun.sleep(20) // shim connects to the gateway on its own
  expect(gw.hub.brainUp).toBe(true)
})

afterAll(async () => {
  phone?.close()
  await client?.close()
  gw?.stop()
})

test('declares itself a channel with permission relay', () => {
  const caps = client.getServerCapabilities() as any
  expect(caps.experimental['claude/channel']).toEqual({})
  expect(caps.experimental['claude/channel/permission']).toEqual({})
  expect(client.getInstructions()).toContain('reply tool')
})

test('exposes only the reply tool', async () => {
  const { tools } = await client.listTools()
  expect(tools.map((t) => t.name)).toEqual(['reply'])
})

test('a phone question arrives as a channel notification and the reply goes back', async () => {
  phone.send(ask('s1', { text: 'how tall is Namsan Tower?', lang: 'en' }))
  const n = await waitNote('notifications/claude/channel')
  expect(n.params.meta).toMatchObject({ id: 's1', lang: 'en', device: 'glasses' })
  expect(n.params.content).toStartWith('how tall is Namsan Tower?')

  const res: any = await client.callTool({ name: 'reply', arguments: { id: 's1', speak: 'About 236 meters.', lang: 'en' } })
  expect(res.isError).toBeFalsy()
  expect(res.content[0].text).toBe('sent')
  expect(await phone.waitFor((m) => m.type === 'reply' && m.id === 's1')).toMatchObject({ speak: 'About 236 meters.' })
})

test('replying twice tells Claude it already answered', async () => {
  const res: any = await client.callTool({ name: 'reply', arguments: { id: 's1', speak: 'again', lang: 'en' } })
  expect(res.isError).toBe(true)
  expect(res.content[0].text).toContain('already answered')
})

test('an invalid reply is rejected before it leaves the shim', async () => {
  const res: any = await client.callTool({ name: 'reply', arguments: { id: 's2', speak: 'hi', lang: 'xx' } })
  expect(res.isError).toBe(true)
  expect(res.content[0].text).toContain('invalid reply')
})

test('permission prompts reach the phone and the verdict comes back to Claude Code', async () => {
  await client.notification({
    method: 'notifications/claude/channel/permission_request',
    params: { request_id: 'hjkmn', tool_name: 'Write', description: 'Save a note', input_preview: '{"file_path":"memory/facts.md"}' },
  } as any)
  expect(await phone.waitFor((m) => m.type === 'approval')).toMatchObject({ request_id: 'hjkmn', tool_name: 'Write' })
  phone.send({ type: 'verdict', request_id: 'hjkmn', behavior: 'deny', via: 'voice' })
  const v = await waitNote('notifications/claude/channel/permission')
  expect(v.params).toEqual({ request_id: 'hjkmn', behavior: 'deny' })
})
