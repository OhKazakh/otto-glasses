#!/usr/bin/env bun
// Otto channel shim: the half of the bridge that Claude Code spawns (stdio MCP server).
// It only relays: gateway events -> channel notifications, reply tool -> gateway,
// permission prompts -> gateway, verdicts -> Claude Code. All state lives in the gateway.
// stdout is the MCP transport; log to stderr only.
import { Server } from '@modelcontextprotocol/sdk/server/index.js'
import { StdioServerTransport } from '@modelcontextprotocol/sdk/server/stdio.js'
import { CallToolRequestSchema, ListToolsRequestSchema } from '@modelcontextprotocol/sdk/types.js'
import { z } from 'zod'
import { loadConfig } from '../shared/config'
import { ReplyBody, describeError, parseJson, type ToShim } from '../shared/protocol'

const cfg = loadConfig()
const GATEWAY_URL = process.env.OTTO_GATEWAY_URL ?? `ws://127.0.0.1:${cfg.port}/shim`
const ACK_TIMEOUT_MS = 5_000

const log = (m: string) => process.stderr.write(`[otto-shim] ${m}\n`)

const INSTRUCTIONS = [
  'Questions from Otto (the wearer\'s glasses/phone) arrive as <channel source="otto" id="..." lang="..." device="..." [file_path="..."]>.',
  'The body is what the wearer said, followed by a [context] line. The wearer hears only what you send with the reply tool; your transcript text never reaches them.',
  'If the tag has file_path, Read that JPEG first: it is the photo for this question.',
  'Answer each id exactly once with the reply tool, passing the same id and the lang to speak in. Then stop: no text after the reply.',
  'Follow the reply rules in CLAUDE.md (short, spoken, no markdown).',
].join(' ')

const REPLY_TOOL = {
  name: 'reply',
  description: 'Speak an answer to the wearer. Call exactly once per question id.',
  inputSchema: {
    type: 'object',
    properties: {
      id: { type: 'string', description: 'The id attribute from the <channel> tag.' },
      speak: { type: 'string', description: 'What to say aloud. Plain sentences, no markdown, 1-3 sentences unless asked for more.' },
      lang: { type: 'string', enum: ['en', 'ru', 'ko', 'es', 'fr', 'de', 'pt', 'it', 'ja'], description: 'Language to speak in: the language the wearer used.' },
      card: { type: 'string', description: 'Optional: a short line (max 80 chars) for the lock screen.' },
      actions: {
        type: 'array',
        description: 'Optional on-phone actions. Set confirm=true for anything that writes (the phone reads it back and waits for yes).',
        items: {
          type: 'object',
          properties: {
            type: { type: 'string', enum: ['reminder.add', 'calendar.add', 'contact.add', 'timer.start', 'map.open', 'photo.request'] },
            params: {
              type: 'object',
              description:
                'reminder.add {title, due?} | calendar.add {title, start, end?, location?, url?} | contact.add {name, phone?, email?, company?} | timer.start {seconds, label?} | map.open {query} | photo.request {reason?}. Dates: ISO 8601 with offset.',
            },
            confirm: { type: 'boolean' },
          },
          required: ['type'],
        },
      },
    },
    required: ['id', 'speak', 'lang'],
  },
}

const mcp = new Server(
  { name: 'otto', version: '0.1.0' },
  {
    capabilities: {
      experimental: { 'claude/channel': {}, 'claude/channel/permission': {} },
      tools: {},
    },
    instructions: INSTRUCTIONS,
  },
)

// ---------------- gateway connection ----------------
let gw: WebSocket | null = null
let ready = false
let backoff = 250
const acks = new Map<string, (ack: Extract<ToShim, { type: 'reply_ack' }>) => void>()

function sendToGateway(msg: object): boolean {
  if (!gw || !ready || gw.readyState !== WebSocket.OPEN) return false
  gw.send(JSON.stringify(msg))
  return true
}

function connectGateway(): void {
  const ws = new WebSocket(GATEWAY_URL)
  gw = ws
  ws.onopen = () => ws.send(JSON.stringify({ type: 'shim_hello', secret: cfg.shimSecret }))
  ws.onmessage = (e) => {
    const msg = parseJson(String(e.data)) as ToShim | undefined
    if (!msg || typeof msg !== 'object') return
    switch (msg.type) {
      case 'shim_ok':
        ready = true
        backoff = 250
        log('connected to gateway')
        return
      case 'event':
        void mcp.notification({ method: 'notifications/claude/channel', params: { content: msg.content, meta: msg.meta } })
        return
      case 'verdict':
        void mcp.notification({
          method: 'notifications/claude/channel/permission',
          params: { request_id: msg.request_id, behavior: msg.behavior },
        })
        return
      case 'reply_ack': {
        const done = acks.get(msg.id)
        if (done) {
          acks.delete(msg.id)
          done(msg)
        }
        return
      }
    }
  }
  ws.onclose = (e) => {
    if (gw === ws) {
      ready = false
      gw = null
    }
    if (e.code === 4001) log('gateway rejected the shim secret; check bridge/.env')
    if (e.code === 4000) return // replaced by a newer shim: this process is stale, stop reconnecting
    setTimeout(connectGateway, backoff)
    backoff = Math.min(backoff * 2, 5_000)
  }
  ws.onerror = () => {} // onclose follows
}

// ---------------- MCP handlers ----------------
mcp.setRequestHandler(ListToolsRequestSchema, async () => ({ tools: [REPLY_TOOL] }))

mcp.setRequestHandler(CallToolRequestSchema, async (req) => {
  if (req.params.name !== 'reply') throw new Error(`unknown tool: ${req.params.name}`)
  const parsed = ReplyBody.safeParse(req.params.arguments)
  if (!parsed.success) return { isError: true, content: [{ type: 'text', text: `invalid reply: ${describeError(parsed.error)}` }] }
  const reply = parsed.data
  const ack = new Promise<Extract<ToShim, { type: 'reply_ack' }> | null>((resolve) => {
    acks.set(reply.id, resolve)
    setTimeout(() => {
      if (acks.delete(reply.id)) resolve(null)
    }, ACK_TIMEOUT_MS)
  })
  if (!sendToGateway({ type: 'reply', ...reply })) {
    acks.delete(reply.id)
    return { isError: true, content: [{ type: 'text', text: 'gateway unreachable; the reply was not delivered' }] }
  }
  const res = await ack
  if (!res) return { isError: true, content: [{ type: 'text', text: 'gateway did not confirm the reply' }] }
  if (res.error) return { isError: true, content: [{ type: 'text', text: res.error }] }
  return { content: [{ type: 'text', text: res.delivered ? 'sent' : 'queued: no phone connected, it will be delivered when one reconnects' }] }
})

const PermissionRequest = z.object({
  method: z.literal('notifications/claude/channel/permission_request'),
  params: z.object({
    request_id: z.string(),
    tool_name: z.string(),
    description: z.string(),
    input_preview: z.string().optional(),
  }),
})

mcp.setNotificationHandler(PermissionRequest, async ({ params }) => {
  const ok = sendToGateway({
    type: 'approval',
    request_id: params.request_id,
    tool_name: params.tool_name,
    description: params.description,
    input_preview: params.input_preview ?? '',
  })
  if (!ok) log(`approval ${params.request_id} not relayed: gateway unreachable (answer it in the terminal)`)
})

await mcp.connect(new StdioServerTransport())
connectGateway()

process.stdin.on('close', () => process.exit(0)) // Claude Code went away
