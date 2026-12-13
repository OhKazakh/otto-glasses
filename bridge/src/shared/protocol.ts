// Otto wire protocol v1. Phone <-> gateway over WebSocket, gateway <-> channel shim over a
// localhost WebSocket. JSON text frames, every message has `type`. See docs/protocol.md.
import { z } from 'zod'

export const PROTOCOL_VERSION = 1

export const Id = z.string().regex(/^[A-Za-z0-9_-]{1,64}$/)
export const Lang = z.enum(['en', 'ru', 'ko', 'es', 'fr', 'de', 'pt', 'it', 'ja'])
export const Source = z.enum(['glasses', 'phone', 'web'])

// Base64 JPEG, decoded size capped at 2 MB (a 720p JPEG is ~100-300 KB).
export const MAX_IMAGE_BYTES = 2 * 1024 * 1024
export const Image = z.object({
  mime: z.literal('image/jpeg'),
  data: z.string().min(4).max(Math.ceil((MAX_IMAGE_BYTES * 4) / 3) + 4),
  w: z.number().int().positive().max(4032),
  h: z.number().int().positive().max(4032),
})

export const Context = z.object({
  time: z.string().max(40), // ISO 8601 with offset
  timezone: z.string().max(64),
  location: z.string().max(200).optional(), // place name or "lat,lon", only when shared
  mode: z.string().max(32).default('normal'),
  battery: z.number().min(0).max(100).optional(),
  source: Source,
  // Calendar events and reminders, read on the phone; sent only when the question is about the schedule.
  agenda: z.array(z.string().max(200)).max(20).optional(),
  // Forecast for the wearer's area (Open-Meteo, fetched on the phone); only for weather questions.
  weather: z.array(z.string().max(200)).max(10).optional(),
})

// Phone-side timings in ms, for the latency dashboard.
export const Timings = z.record(z.string().regex(/^[a-z_]{1,24}$/), z.number().min(0).max(600_000))

export const ActionType = z.enum([
  'reminder.add',
  'calendar.add',
  'contact.add',
  'timer.start',
  'map.open',
  'photo.request',
])
export const Action = z.object({
  type: ActionType,
  params: z.record(z.string(), z.unknown()).default({}),
  confirm: z.boolean().default(false),
})

// ---------- phone -> gateway ----------
export const Hello = z.object({
  type: z.literal('hello'),
  token: z.string().min(16).max(256),
  device: z.string().max(64).default('unknown'),
  appVersion: z.string().max(32).optional(),
  protocol: z.number().int().default(PROTOCOL_VERSION),
})
export const Ask = z.object({
  type: z.literal('ask'),
  id: Id,
  text: z.string().min(1).max(4000),
  lang: Lang,
  image: Image.optional(),
  context: Context,
  timings: Timings.optional(),
  queue_if_offline: z.boolean().default(false),
})
export const Verdict = z.object({
  type: z.literal('verdict'),
  request_id: z.string().regex(/^[a-km-z]{5}$/),
  behavior: z.enum(['allow', 'deny']),
  via: z.enum(['voice', 'nod', 'tap']).default('tap'),
})
export const ActionResult = z.object({
  type: z.literal('action_result'),
  id: Id,
  action_index: z.number().int().min(0).max(15),
  ok: z.boolean(),
  detail: z.string().max(500).optional(),
})
export const Ping = z.object({ type: z.literal('ping') })
// What Otto keeps on the Mac (counts and sizes only), and deleting all of it.
// The phone asks the wearer to confirm before it sends a delete.
export const Storage = z.object({ type: z.literal('storage') })
export const StorageDelete = z.object({ type: z.literal('storage_delete'), what: z.literal('all'), confirmed: z.literal(true) })

export const PhoneMessage = z.discriminatedUnion('type', [Hello, Ask, Verdict, ActionResult, Ping, Storage, StorageDelete])
export type PhoneMessage = z.infer<typeof PhoneMessage>
export type AskMessage = z.infer<typeof Ask>

// ---------- reply payload (shim -> gateway -> phone) ----------
export const ReplyBody = z.object({
  id: Id,
  speak: z.string().min(1).max(2000),
  lang: Lang,
  card: z.string().max(80).optional(),
  actions: z.array(Action).max(8).optional(),
})
export type ReplyBody = z.infer<typeof ReplyBody>

export const ApprovalBody = z.object({
  request_id: z.string().regex(/^[a-km-z]{5}$/),
  tool_name: z.string().max(200),
  description: z.string().max(4000),
  input_preview: z.string().max(20000).default(''),
})
export type ApprovalBody = z.infer<typeof ApprovalBody>

// ---------- shim <-> gateway ----------
export const ShimHello = z.object({ type: z.literal('shim_hello'), secret: z.string().min(16).max(256) })
export const ShimReply = ReplyBody.extend({ type: z.literal('reply') })
export const ShimApproval = ApprovalBody.extend({ type: z.literal('approval') })
export const ShimMessage = z.discriminatedUnion('type', [ShimHello, ShimReply, ShimApproval])
export type ShimMessage = z.infer<typeof ShimMessage>

// Gateway -> shim
export type ToShim =
  | { type: 'shim_ok' }
  | { type: 'event'; id: string; content: string; meta: Record<string, string> }
  | { type: 'verdict'; request_id: string; behavior: 'allow' | 'deny' }
  | { type: 'reply_ack'; id: string; delivered: boolean; error?: string }

// Gateway -> phone
export type ToPhone =
  | { type: 'hello_ok'; protocol: number; brain: 'up' | 'down' }
  | { type: 'brain'; state: 'up' | 'down' }
  | { type: 'ack'; id: string; received_at: number; queued: boolean }
  | ({ type: 'reply' } & ReplyBody)
  | ({ type: 'approval' } & ApprovalBody)
  | { type: 'approval_closed'; request_id: string }
  | { type: 'error'; id?: string; code: ErrorCode; message: string }
  | { type: 'pong' }
  | { type: 'storage_info'; items: StorageItemWire[]; visual_ttl_hours: number; deleted?: number }

export interface StorageItemWire {
  name: string
  kind: 'notes' | 'photos' | 'temp'
  count: number
  bytes: number
}

export type ErrorCode =
  | 'bad_message'
  | 'unauthorized'
  | 'brain_offline'
  | 'duplicate_id'
  | 'bad_image'
  | 'unknown_request'
  | 'queue_full'
  | 'expired'

export function parseJson(raw: string | Buffer): unknown {
  try {
    return JSON.parse(typeof raw === 'string' ? raw : raw.toString('utf8'))
  } catch {
    return undefined
  }
}

// Short, readable reason from a zod error, without echoing message contents back.
export function describeError(err: z.ZodError): string {
  const first = err.issues[0]
  if (!first) return 'invalid message'
  const path = first.path.join('.') || '(root)'
  return `${path}: ${first.message}`.slice(0, 200)
}

// The text the brain sees for an ask. Kept compact: every token here is paid for on each turn.
export function renderEvent(ask: AskMessage, filePath?: string): { content: string; meta: Record<string, string> } {
  const c = ask.context
  const bits = [`time=${c.time} ${c.timezone}`]
  if (c.location) bits.push(`location=${c.location}`)
  if (c.battery !== undefined) bits.push(`battery=${Math.round(c.battery)}%`)
  if (c.mode && c.mode !== 'normal') bits.push(`mode=${c.mode}`)
  const meta: Record<string, string> = { id: ask.id, lang: ask.lang, device: c.source }
  if (filePath) meta.file_path = filePath
  let content = `${ask.text}\n[${bits.join(' · ')}]`
  if (c.agenda?.length) content += `\n[agenda]\n${c.agenda.map(l => `- ${l}`).join('\n')}`
  else if (c.agenda) content += '\n[agenda: nothing in the next two days]'
  if (c.weather?.length) content += `\n[weather]\n${c.weather.map(l => `- ${l}`).join('\n')}`
  return { content, meta }
}
