// The brain's side of the /shim WebSocket: authenticate, reconnect, send replies and wait for the
// gateway to confirm them. Used by the Claude Code channel shim and by the other-model brains.
import { parseJson, type ReplyBody, type ToShim } from './protocol'

export type ReplyAck = Extract<ToShim, { type: 'reply_ack' }>
export type BrainInput = Extract<ToShim, { type: 'event' | 'verdict' }>

const ACK_TIMEOUT_MS = 5_000

export function gatewayLink(o: { url: string; secret: string; log: (m: string) => void; onMessage: (msg: BrainInput) => void }) {
  let gw: WebSocket | null = null
  let ready = false
  let backoff = 250
  const acks = new Map<string, (ack: ReplyAck) => void>()

  function send(msg: object): boolean {
    if (!gw || !ready || gw.readyState !== WebSocket.OPEN) return false
    gw.send(JSON.stringify(msg))
    return true
  }

  function connect(): void {
    const ws = new WebSocket(o.url)
    gw = ws
    ws.onopen = () => ws.send(JSON.stringify({ type: 'shim_hello', secret: o.secret }))
    ws.onmessage = (e) => {
      const msg = parseJson(String(e.data)) as ToShim | undefined
      if (!msg || typeof msg !== 'object') return
      switch (msg.type) {
        case 'shim_ok':
          ready = true
          backoff = 250
          o.log('connected to gateway')
          return
        case 'event':
        case 'verdict':
          o.onMessage(msg)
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
      if (e.code === 4001) o.log('gateway rejected the shim secret; check bridge/.env')
      if (e.code === 4000) return // replaced by a newer brain: this process is stale, stop reconnecting
      setTimeout(connect, backoff)
      backoff = Math.min(backoff * 2, 5_000)
    }
    ws.onerror = () => {} // onclose follows
  }

  // 'unreachable': never sent. null: sent, but the gateway didn't confirm it.
  async function reply(body: ReplyBody): Promise<ReplyAck | 'unreachable' | null> {
    const ack = new Promise<ReplyAck | null>((resolve) => {
      acks.set(body.id, resolve)
      setTimeout(() => {
        if (acks.delete(body.id)) resolve(null)
      }, ACK_TIMEOUT_MS)
    })
    if (!send({ type: 'reply', ...body })) {
      acks.delete(body.id)
      return 'unreachable'
    }
    return ack
  }

  return { connect, send, reply }
}
