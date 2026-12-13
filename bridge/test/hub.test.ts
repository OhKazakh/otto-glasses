import { beforeEach, describe, expect, test } from 'bun:test'
import { existsSync } from 'fs'
import { join } from 'path'
import { Hub, secretsEqual, type LatencyRecord } from '../src/gateway/hub'
import { Inbox } from '../src/gateway/inbox'
import { FakePeer, JPEG_B64, PNG_B64, SHIM_SECRET, TOKEN, ask, tempState } from './helpers'

let clock: number
let hub: Hub
let inbox: Inbox
let logs: LatencyRecord[]
let n: number

const j = (m: object) => JSON.stringify(m)

function setup() {
  clock = 1_000_000
  logs = []
  n = 0
  inbox = new Inbox(join(tempState(), 'inbox'), 60_000)
  hub = new Hub({ token: TOKEN, shimSecret: SHIM_SECRET, inbox, queueMax: 2, queueTtlMs: 60_000, now: () => clock, log: (r) => logs.push(r) })
}
function phone() {
  const p = new FakePeer(`p${++n}`)
  hub.onPhoneMessage(p, j({ type: 'hello', token: TOKEN, device: 'iphone' }))
  return p
}
function shim() {
  const s = new FakePeer(`s${++n}`)
  hub.onShimMessage(s, j({ type: 'shim_hello', secret: SHIM_SECRET }))
  return s
}

beforeEach(setup)

describe('phone auth', () => {
  test('hello with the right token is accepted and told the brain state', () => {
    const p = phone()
    expect(p.last()).toEqual({ type: 'hello_ok', protocol: 1, brain: 'down' })
    expect(hub.phoneCount).toBe(1)
  })
  test('wrong token closes with 4001', () => {
    const p = new FakePeer('x')
    hub.onPhoneMessage(p, j({ type: 'hello', token: 'wrong-token-but-long-enough' }))
    expect(p.closed?.code).toBe(4001)
    expect(hub.phoneCount).toBe(0)
  })
  test('anything before hello closes with 4001', () => {
    const p = new FakePeer('x')
    hub.onPhoneMessage(p, j(ask('a1')))
    expect(p.closed?.code).toBe(4001)
  })
  test('garbage before hello closes, garbage after hello only errors', () => {
    const a = new FakePeer('x')
    hub.onPhoneMessage(a, 'not json')
    expect(a.closed?.code).toBe(4002)
    const b = phone()
    hub.onPhoneMessage(b, 'not json')
    expect(b.closed).toBeNull()
    expect(b.last().code).toBe('bad_message')
  })
  test('ping gets pong', () => {
    const p = phone()
    hub.onPhoneMessage(p, j({ type: 'ping' }))
    expect(p.last()).toEqual({ type: 'pong' })
  })
  test('secretsEqual', () => {
    expect(secretsEqual('abc', 'abc')).toBe(true)
    expect(secretsEqual('abc', 'abd')).toBe(false)
    expect(secretsEqual('abc', 'abcd')).toBe(false)
  })
})

describe('shim auth', () => {
  test('wrong secret is closed', () => {
    const s = new FakePeer('s')
    hub.onShimMessage(s, j({ type: 'shim_hello', secret: 'wrong-secret-long-enough' }))
    expect(s.closed?.code).toBe(4001)
    expect(hub.brainUp).toBe(false)
  })
  test('a new shim replaces the old one and phones hear brain up', () => {
    const p = phone()
    const s1 = shim()
    expect(p.last()).toEqual({ type: 'brain', state: 'up' })
    const s2 = shim()
    expect(s1.closed?.code).toBe(4000)
    expect(hub.brainUp).toBe(true)
    hub.onShimClose(s1) // the stale close must not take the brain down
    expect(hub.brainUp).toBe(true)
    hub.onShimClose(s2)
    expect(hub.brainUp).toBe(false)
    expect(p.last()).toEqual({ type: 'brain', state: 'down' })
  })
})

describe('ask and reply', () => {
  test('ask goes to the brain as a channel event, reply comes back to that phone', () => {
    const s = shim()
    const p = phone()
    const other = phone()
    hub.onPhoneMessage(p, j(ask('a1', { timings: { stt: 300 } })))
    expect(p.last()).toMatchObject({ type: 'ack', id: 'a1', queued: false })
    const ev = s.last('event')
    expect(ev.meta).toEqual({ id: 'a1', lang: 'en', device: 'glasses' })
    expect(ev.content).toStartWith('what is this?\n[')

    clock += 2500
    hub.onShimMessage(s, j({ type: 'reply', id: 'a1', speak: 'A cat.', lang: 'en', card: 'Cat' }))
    expect(p.last()).toEqual({ type: 'reply', id: 'a1', speak: 'A cat.', lang: 'en', card: 'Cat' })
    expect(other.of('reply')).toHaveLength(0)
    expect(s.last()).toEqual({ type: 'reply_ack', id: 'a1', delivered: true })
    expect(logs[0]).toMatchObject({ id: 'a1', brain_ms: 2500, to_brain_ms: 0, delivered: true, has_image: false, phone: { stt: 300 } })
  })

  test('a photo is written to the inbox, passed as file_path, and deleted after the reply', () => {
    const s = shim()
    const p = phone()
    hub.onPhoneMessage(p, j(ask('a1', { image: { mime: 'image/jpeg', data: JPEG_B64, w: 1280, h: 720 } })))
    const path = s.last('event').meta.file_path
    expect(path).toBe(join(inbox.dir, 'a1.jpg'))
    expect(existsSync(path)).toBe(true)
    hub.onShimMessage(s, j({ type: 'reply', id: 'a1', speak: 'A receipt.', lang: 'en' }))
    expect(existsSync(path)).toBe(false)
  })

  test('a non-JPEG image is refused and nothing reaches the brain', () => {
    const s = shim()
    const p = phone()
    hub.onPhoneMessage(p, j(ask('a1', { image: { mime: 'image/jpeg', data: PNG_B64, w: 10, h: 10 } })))
    expect(p.last()).toMatchObject({ type: 'error', id: 'a1', code: 'bad_image' })
    expect(s.of('event')).toHaveLength(0)
  })

  test('duplicate ids are refused', () => {
    shim()
    const p = phone()
    hub.onPhoneMessage(p, j(ask('a1')))
    hub.onPhoneMessage(p, j(ask('a1')))
    expect(p.last()).toMatchObject({ type: 'error', code: 'duplicate_id' })
  })

  test('a second reply to the same id is refused so the brain learns it already answered', () => {
    const s = shim()
    const p = phone()
    hub.onPhoneMessage(p, j(ask('a1')))
    hub.onShimMessage(s, j({ type: 'reply', id: 'a1', speak: 'one', lang: 'en' }))
    hub.onShimMessage(s, j({ type: 'reply', id: 'a1', speak: 'two', lang: 'en' }))
    expect(p.of('reply')).toHaveLength(1)
    expect(s.last()).toMatchObject({ type: 'reply_ack', id: 'a1', delivered: false })
    expect(s.last().error).toContain('already answered')
  })

  test('a reply whose phone left is held and delivered when a phone reconnects', () => {
    const s = shim()
    const p = phone()
    hub.onPhoneMessage(p, j(ask('a1')))
    hub.onPhoneClose(p)
    hub.onShimMessage(s, j({ type: 'reply', id: 'a1', speak: 'Later.', lang: 'en' }))
    expect(s.last()).toEqual({ type: 'reply_ack', id: 'a1', delivered: false })
    const p2 = phone()
    expect(p2.of('reply')[0]).toMatchObject({ id: 'a1', speak: 'Later.' })
  })
})

describe('brain offline', () => {
  test('without queueing the phone gets brain_offline immediately and the photo is dropped', () => {
    const p = phone()
    hub.onPhoneMessage(p, j(ask('a1', { image: { mime: 'image/jpeg', data: JPEG_B64, w: 1, h: 1 } })))
    expect(p.last()).toMatchObject({ type: 'error', id: 'a1', code: 'brain_offline' })
    expect(existsSync(join(inbox.dir, 'a1.jpg'))).toBe(false)
  })

  test('queued asks are delivered in order when the brain connects', () => {
    const p = phone()
    hub.onPhoneMessage(p, j(ask('a1', { queue_if_offline: true })))
    hub.onPhoneMessage(p, j(ask('a2', { queue_if_offline: true })))
    expect(p.of('ack').map((a) => a.queued)).toEqual([true, true])
    hub.onPhoneMessage(p, j(ask('a3', { queue_if_offline: true })))
    expect(p.last()).toMatchObject({ code: 'queue_full', id: 'a3' })
    clock += 5000
    const s = shim()
    expect(s.of('event').map((e) => e.id)).toEqual(['a1', 'a2'])
    hub.onShimMessage(s, j({ type: 'reply', id: 'a1', speak: 'ok', lang: 'en' }))
    expect(logs[0]?.to_brain_ms).toBe(5000)
  })

  test('queued asks expire', () => {
    const p = phone()
    hub.onPhoneMessage(p, j(ask('a1', { queue_if_offline: true })))
    clock += 61_000
    hub.tick()
    expect(p.last()).toMatchObject({ type: 'error', id: 'a1', code: 'expired' })
    const s = shim()
    expect(s.of('event')).toHaveLength(0)
  })

  test('if the brain drops mid-question the phone is told, and the photo is removed', () => {
    const s = shim()
    const p = phone()
    hub.onPhoneMessage(p, j(ask('a1', { image: { mime: 'image/jpeg', data: JPEG_B64, w: 1, h: 1 } })))
    hub.onShimClose(s)
    expect(p.of('error')[0]).toMatchObject({ id: 'a1', code: 'brain_offline' })
    expect(existsSync(join(inbox.dir, 'a1.jpg'))).toBe(false)
  })
})

describe('permission relay', () => {
  const approval = { type: 'approval', request_id: 'qwert', tool_name: 'Write', description: 'Write memory/facts.md', input_preview: '{"file_path":"memory/facts.md"}' }

  test('approval reaches every phone, verdict goes back to the brain once', () => {
    const s = shim()
    const p1 = phone()
    const p2 = phone()
    hub.onShimMessage(s, j(approval))
    expect(p1.last()).toMatchObject({ type: 'approval', request_id: 'qwert', tool_name: 'Write' })
    expect(p2.last()).toMatchObject({ type: 'approval', request_id: 'qwert' })
    hub.onPhoneMessage(p1, j({ type: 'verdict', request_id: 'qwert', behavior: 'allow', via: 'voice' }))
    expect(s.last()).toEqual({ type: 'verdict', request_id: 'qwert', behavior: 'allow' })
    expect(p2.last()).toEqual({ type: 'approval_closed', request_id: 'qwert' })
    hub.onPhoneMessage(p2, j({ type: 'verdict', request_id: 'qwert', behavior: 'deny' }))
    expect(p2.last()).toMatchObject({ type: 'error', code: 'unknown_request' })
    expect(s.of('verdict')).toHaveLength(1)
  })

  test('a phone that connects later still sees the open approval', () => {
    const s = shim()
    hub.onShimMessage(s, j(approval))
    const p = phone()
    expect(p.of('approval')).toHaveLength(1)
  })

  test('verdicts for unknown ids never reach the brain', () => {
    const s = shim()
    const p = phone()
    hub.onPhoneMessage(p, j({ type: 'verdict', request_id: 'zzzzz', behavior: 'allow' }))
    expect(s.of('verdict')).toHaveLength(0)
  })

  test('approvals close when the brain goes away or they expire', () => {
    const s = shim()
    const p = phone()
    hub.onShimMessage(s, j(approval))
    hub.onShimClose(s)
    expect(p.of('approval_closed')).toHaveLength(1)
    expect(hub.openApprovals).toEqual([])

    const s2 = shim()
    hub.onShimMessage(s2, j({ ...approval, request_id: 'asdfg' }))
    clock += 11 * 60_000
    hub.tick()
    expect(hub.openApprovals).toEqual([])
  })
})
