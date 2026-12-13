// Gateway routing logic, independent of sockets so it can be tested directly.
// Phones (and the test page) talk the phone protocol; one channel shim connects on behalf of the brain.
import { createHash, timingSafeEqual } from 'crypto'
import { join } from 'path'
import {
  PROTOCOL_VERSION,
  PhoneMessage,
  ShimMessage,
  describeError,
  parseJson,
  renderEvent,
  type ApprovalBody,
  type AskMessage,
  type ErrorCode,
  type ReplyBody,
  type StorageItemWire,
  type ToPhone,
  type ToShim,
} from '../shared/protocol'
import type { Inbox } from './inbox'

export interface Peer {
  readonly id: string
  send(msg: object): void
  close(code: number, reason: string): void
}

export interface LatencyRecord {
  id: string
  source: string
  has_image: boolean
  phone: Record<string, number>
  received_at: number
  to_brain_ms: number | null // time from receipt until the event went to the brain (queue wait)
  brain_ms: number | null // time from event to reply
  delivered: boolean
}

export interface HubOptions {
  token: string
  shimSecret: string
  inbox: Inbox
  queueMax: number
  queueTtlMs: number
  approvalTtlMs?: number
  outboxTtlMs?: number
  now?: () => number
  log?: (rec: LatencyRecord) => void
  info?: (msg: string) => void
  storage?: {
    info(): StorageItemWire[]
    deleteAll(): number
    adoptPhoto(id: string, inboxPath: string): boolean
    ttlHours: number
  }
}

interface Pending {
  ask: AskMessage
  phoneId: string
  receivedAt: number
  toBrainAt: number | null
  hasImage: boolean
  event: { content: string; meta: Record<string, string> }
}

export function secretsEqual(a: string, b: string): boolean {
  const ha = createHash('sha256').update(a).digest()
  const hb = createHash('sha256').update(b).digest()
  return timingSafeEqual(ha, hb) && a.length === b.length
}

export class Hub {
  private phones = new Map<string, Peer>() // authenticated phones and test pages
  private shim: Peer | null = null
  private pending = new Map<string, Pending>() // asks the brain hasn't answered yet (sent or queued)
  private queue: string[] = [] // ids of pending asks waiting for the brain, oldest first
  private outbox: { reply: ReplyBody; at: number }[] = [] // replies no phone was connected to receive
  private approvals = new Map<string, ApprovalBody & { at: number }>()
  private seen = new Map<string, number>() // recent ask ids, to reject duplicates
  private now: () => number
  private approvalTtlMs: number
  private outboxTtlMs: number

  constructor(private o: HubOptions) {
    this.now = o.now ?? Date.now
    this.approvalTtlMs = o.approvalTtlMs ?? 10 * 60_000
    this.outboxTtlMs = o.outboxTtlMs ?? 10 * 60_000
  }

  get brainUp(): boolean {
    return this.shim !== null
  }
  isPhone(peerId: string): boolean {
    return this.phones.has(peerId)
  }
  get phoneCount(): number {
    return this.phones.size
  }
  get openApprovals(): string[] {
    return [...this.approvals.keys()]
  }
  get queuedCount(): number {
    return this.queue.length
  }

  // ---------------- phones ----------------

  onPhoneMessage(peer: Peer, raw: string | Buffer): void {
    const parsed = PhoneMessage.safeParse(parseJson(raw))
    const authed = this.phones.has(peer.id)
    if (!parsed.success) {
      this.toPhone(peer, { type: 'error', code: 'bad_message', message: describeError(parsed.error) })
      if (!authed) peer.close(4002, 'bad message')
      return
    }
    const msg = parsed.data
    if (!authed) {
      if (msg.type !== 'hello' || !secretsEqual(msg.token, this.o.token)) {
        this.toPhone(peer, { type: 'error', code: 'unauthorized', message: 'send hello with the pairing token first' })
        peer.close(4001, 'unauthorized')
        return
      }
      this.phones.set(peer.id, peer)
      this.toPhone(peer, { type: 'hello_ok', protocol: PROTOCOL_VERSION, brain: this.brainUp ? 'up' : 'down' })
      this.flushOutbox(peer)
      for (const a of this.approvals.values()) {
        const { at, ...body } = a
        this.toPhone(peer, { type: 'approval', ...body })
      }
      this.o.info?.(`phone ${peer.id} connected (${msg.device})`)
      return
    }

    switch (msg.type) {
      case 'hello':
        this.toPhone(peer, { type: 'hello_ok', protocol: PROTOCOL_VERSION, brain: this.brainUp ? 'up' : 'down' })
        return
      case 'ping':
        this.toPhone(peer, { type: 'pong' })
        return
      case 'ask':
        this.handleAsk(peer, msg)
        return
      case 'verdict': {
        const open = this.approvals.get(msg.request_id)
        if (!open || !this.shim) {
          this.toPhone(peer, { type: 'error', code: 'unknown_request', message: 'no open approval with that id' })
          return
        }
        this.approvals.delete(msg.request_id)
        this.toShim({ type: 'verdict', request_id: msg.request_id, behavior: msg.behavior })
        this.broadcast({ type: 'approval_closed', request_id: msg.request_id })
        this.o.info?.(`verdict ${msg.behavior} for ${open.tool_name} via ${msg.via}`)
        return
      }
      case 'action_result':
        this.o.info?.(`action ${msg.id}#${msg.action_index} ${msg.ok ? 'ok' : 'failed'}`)
        return
      case 'storage':
      case 'storage_delete': {
        const st = this.o.storage
        if (!st) {
          this.toPhone(peer, { type: 'error', code: 'bad_message', message: 'storage is not available here' })
          return
        }
        let deleted: number | undefined
        if (msg.type === 'storage_delete') {
          deleted = st.deleteAll()
          this.o.info?.(`storage: deleted everything (${deleted} files) at the phone's request`)
        }
        this.toPhone(peer, { type: 'storage_info', items: st.info(), visual_ttl_hours: st.ttlHours, deleted })
        return
      }
    }
  }

  onPhoneClose(peer: Peer): void {
    this.phones.delete(peer.id)
  }

  private handleAsk(peer: Peer, ask: AskMessage): void {
    const t = this.now()
    if (this.seen.has(ask.id) || this.pending.has(ask.id)) {
      this.err(peer, ask.id, 'duplicate_id', 'this id was already used')
      return
    }
    this.seen.set(ask.id, t)

    let filePath: string | undefined
    if (ask.image) {
      const res = this.o.inbox.write(ask.id, ask.image.data)
      if ('error' in res) {
        this.err(peer, ask.id, 'bad_image', res.error)
        return
      }
      filePath = res.path
    }
    const p: Pending = {
      ask,
      phoneId: peer.id,
      receivedAt: t,
      toBrainAt: null,
      hasImage: !!filePath,
      event: renderEvent(ask, filePath),
    }

    if (this.shim) {
      this.pending.set(ask.id, p)
      this.sendToBrain(p)
      this.toPhone(peer, { type: 'ack', id: ask.id, received_at: t, queued: false })
      return
    }
    if (!ask.queue_if_offline) {
      this.o.inbox.remove(ask.id)
      this.err(peer, ask.id, 'brain_offline', 'the brain session is not running')
      return
    }
    if (this.queue.length >= this.o.queueMax) {
      this.o.inbox.remove(ask.id)
      this.err(peer, ask.id, 'queue_full', 'too many questions waiting for the brain')
      return
    }
    this.pending.set(ask.id, p)
    this.queue.push(ask.id)
    this.toPhone(peer, { type: 'ack', id: ask.id, received_at: t, queued: true })
  }

  /** When the brain last got a question, and whether it still owes an answer. */
  lastBrainAt = 0
  get busy(): boolean {
    return this.pending.size > 0
  }

  private sendToBrain(p: Pending): void {
    p.toBrainAt = this.now()
    this.lastBrainAt = p.toBrainAt
    this.toShim({ type: 'event', id: p.ask.id, content: p.event.content, meta: p.event.meta })
  }

  // ---------------- shim ----------------

  // Returns false if the peer was rejected (caller closes it).
  onShimMessage(peer: Peer, raw: string | Buffer): void {
    const parsed = ShimMessage.safeParse(parseJson(raw))
    const isCurrent = this.shim?.id === peer.id
    if (!parsed.success) {
      if (!isCurrent) peer.close(4002, 'bad message')
      else this.o.info?.(`shim sent a bad message: ${describeError(parsed.error)}`)
      return
    }
    const msg = parsed.data
    if (!isCurrent) {
      if (msg.type !== 'shim_hello' || !secretsEqual(msg.secret, this.o.shimSecret)) {
        peer.close(4001, 'unauthorized')
        return
      }
      const old = this.shim
      this.shim = peer
      if (old) old.close(4000, 'replaced by a new shim')
      peer.send({ type: 'shim_ok' } satisfies ToShim)
      this.o.info?.('brain connected')
      this.broadcast({ type: 'brain', state: 'up' })
      this.flushQueue()
      return
    }

    switch (msg.type) {
      case 'shim_hello':
        peer.send({ type: 'shim_ok' } satisfies ToShim)
        return
      case 'reply': {
        const { type, ...reply } = msg
        this.deliverReply(reply)
        return
      }
      case 'approval': {
        const { type, ...body } = msg
        this.approvals.set(body.request_id, { ...body, at: this.now() })
        this.broadcast({ type: 'approval', ...body })
        return
      }
    }
  }

  onShimClose(peer: Peer): void {
    if (this.shim?.id !== peer.id) return
    this.shim = null
    this.o.info?.('brain disconnected')
    this.broadcast({ type: 'brain', state: 'down' })
    for (const id of this.approvals.keys()) this.broadcast({ type: 'approval_closed', request_id: id })
    this.approvals.clear()
    // Asks already handed to the old brain will never be answered.
    for (const [id, p] of this.pending) {
      if (p.toBrainAt === null) continue
      this.pending.delete(id)
      this.o.inbox.remove(id)
      const phone = this.phones.get(p.phoneId)
      if (phone) this.err(phone, id, 'brain_offline', 'the brain session stopped before answering')
    }
  }

  private deliverReply(reply: ReplyBody): void {
    const p = this.pending.get(reply.id)
    if (!p || p.toBrainAt === null) {
      this.toShim({ type: 'reply_ack', id: reply.id, delivered: false, error: 'unknown id: already answered or never asked' })
      return
    }
    this.pending.delete(reply.id)
    if (p.hasImage) {
      try {
        if (this.o.storage?.adoptPhoto(reply.id, join(this.o.inbox.dir, `${reply.id}.jpg`))) {
          this.o.info?.(`memory: kept the photo for ${reply.id}`)
        }
      } catch {}
    }
    this.o.inbox.remove(reply.id)
    const t = this.now()
    const phone = this.phones.get(p.phoneId) ?? this.phones.values().next().value
    if (phone) this.toPhone(phone, { type: 'reply', ...reply })
    else this.outbox.push({ reply, at: t })
    this.toShim({ type: 'reply_ack', id: reply.id, delivered: !!phone })
    this.o.log?.({
      id: reply.id,
      source: p.ask.context.source,
      has_image: p.hasImage,
      phone: p.ask.timings ?? {},
      received_at: p.receivedAt,
      to_brain_ms: p.toBrainAt - p.receivedAt,
      brain_ms: t - p.toBrainAt,
      delivered: !!phone,
    })
  }

  private flushQueue(): void {
    const t = this.now()
    const ids = this.queue.splice(0)
    for (const id of ids) {
      const p = this.pending.get(id)
      if (!p) continue
      if (t - p.receivedAt > this.o.queueTtlMs) {
        this.expire(id, p)
        continue
      }
      this.sendToBrain(p)
    }
  }

  private flushOutbox(peer: Peer): void {
    const t = this.now()
    const items = this.outbox.splice(0)
    for (const { reply, at } of items) if (t - at <= this.outboxTtlMs) this.toPhone(peer, { type: 'reply', ...reply })
  }

  private expire(id: string, p: Pending): void {
    this.pending.delete(id)
    this.o.inbox.remove(id)
    const phone = this.phones.get(p.phoneId)
    if (phone) this.err(phone, id, 'expired', 'the brain was offline too long')
  }

  // Periodic housekeeping: expired queue items, approvals, outbox, duplicate-id memory, old inbox files.
  tick(): void {
    const t = this.now()
    this.queue = this.queue.filter((id) => {
      const p = this.pending.get(id)
      if (!p) return false
      if (t - p.receivedAt > this.o.queueTtlMs) {
        this.expire(id, p)
        return false
      }
      return true
    })
    for (const [id, a] of this.approvals)
      if (t - a.at > this.approvalTtlMs) {
        this.approvals.delete(id)
        this.broadcast({ type: 'approval_closed', request_id: id })
      }
    this.outbox = this.outbox.filter((o) => t - o.at <= this.outboxTtlMs)
    for (const [id, at] of this.seen) if (t - at > 60 * 60_000) this.seen.delete(id)
    this.o.inbox.sweep(t)
  }

  // ---------------- helpers ----------------

  private toPhone(peer: Peer, msg: ToPhone): void {
    peer.send(msg)
  }
  private toShim(msg: ToShim): void {
    this.shim?.send(msg)
  }
  private broadcast(msg: ToPhone): void {
    for (const p of this.phones.values()) p.send(msg)
  }
  private err(peer: Peer, id: string, code: ErrorCode, message: string): void {
    this.toPhone(peer, { type: 'error', id, code, message })
  }
}
