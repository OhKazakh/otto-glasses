import { describe, expect, test } from 'bun:test'
import { PhoneMessage, ReplyBody, ShimMessage, renderEvent, Ask } from '../src/shared/protocol'
import { parseEnvFile } from '../src/shared/config'
import { ask, JPEG_B64 } from './helpers'

describe('phone messages', () => {
  test('accepts a minimal ask and fills defaults', () => {
    const r = PhoneMessage.safeParse(ask('a1'))
    expect(r.success).toBe(true)
    if (r.success && r.data.type === 'ask') {
      expect(r.data.queue_if_offline).toBe(false)
      expect(r.data.context.mode).toBe('normal')
    }
  })

  test('accepts an ask with a photo and timings', () => {
    const m = ask('a2', { image: { mime: 'image/jpeg', data: JPEG_B64, w: 1280, h: 720 }, timings: { wake: 120, stt: 400 } })
    expect(PhoneMessage.safeParse(m).success).toBe(true)
  })

  test.each([
    ['bad id characters', ask('has space')],
    ['unknown language', ask('a3', { lang: 'xx' })],
    ['png mime', ask('a4', { image: { mime: 'image/png', data: JPEG_B64, w: 10, h: 10 } })],
    ['empty text', ask('a5', { text: '' })],
    ['missing context', { type: 'ask', id: 'a6', text: 'hi', lang: 'en' }],
    ['unknown type', { type: 'nope' }],
  ])('rejects %s', (_name, msg) => {
    expect(PhoneMessage.safeParse(msg).success).toBe(false)
  })

  test('verdict ids use the Claude Code alphabet (no l)', () => {
    expect(PhoneMessage.safeParse({ type: 'verdict', request_id: 'abcde', behavior: 'allow' }).success).toBe(true)
    expect(PhoneMessage.safeParse({ type: 'verdict', request_id: 'abcle', behavior: 'allow' }).success).toBe(false)
    expect(PhoneMessage.safeParse({ type: 'verdict', request_id: 'ABCDE', behavior: 'deny' }).success).toBe(false)
  })
})

describe('replies', () => {
  test('reply with actions defaults confirm to false', () => {
    const r = ReplyBody.parse({ id: 'a1', speak: 'Hi.', lang: 'ko', actions: [{ type: 'timer.start', params: { seconds: 60 } }] })
    expect(r.actions?.[0]?.confirm).toBe(false)
  })
  test('rejects unknown action types and long cards', () => {
    expect(ReplyBody.safeParse({ id: 'a1', speak: 'x', lang: 'en', actions: [{ type: 'email.send' }] }).success).toBe(false)
    expect(ReplyBody.safeParse({ id: 'a1', speak: 'x', lang: 'en', card: 'x'.repeat(81) }).success).toBe(false)
  })
  test('shim messages', () => {
    expect(ShimMessage.safeParse({ type: 'reply', id: 'a1', speak: 'ok', lang: 'en' }).success).toBe(true)
    expect(ShimMessage.safeParse({ type: 'approval', request_id: 'qwert', tool_name: 'Bash', description: 'd' }).success).toBe(true)
  })
})

describe('renderEvent', () => {
  test('puts routing data in meta and context in one compact line', () => {
    const a = Ask.parse(ask('a1', { context: { time: 't', timezone: 'Asia/Tokyo', source: 'phone', battery: 81.6, mode: 'study', location: 'Library' } }))
    const ev = renderEvent(a, '/tmp/x/a1.jpg')
    expect(ev.meta).toEqual({ id: 'a1', lang: 'en', device: 'phone', file_path: '/tmp/x/a1.jpg' })
    expect(ev.content).toBe('what is this?\n[time=t Asia/Tokyo · location=Library · battery=82% · mode=study]')
    for (const k of Object.keys(ev.meta)) expect(k).toMatch(/^[A-Za-z0-9_]+$/) // channel meta keys must be identifiers
  })
  test('omits file_path without a photo and mode when normal', () => {
    const ev = renderEvent(Ask.parse(ask('a2')))
    expect(ev.meta.file_path).toBeUndefined()
    expect(ev.content).not.toContain('mode=')
    expect(ev.content).not.toContain('agenda')
  })
  test('adds the agenda as a list only when the phone sent one', () => {
    const ctx = { time: 't', timezone: 'Asia/Tokyo', source: 'phone' }
    const full = renderEvent(Ask.parse(ask('a3', { context: { ...ctx, agenda: ['Sat 6 Dec 10:00–11:00 Gym', 'Reminder: call mom (due Sat 18:00)'] } })))
    expect(full.content).toBe('what is this?\n[time=t Asia/Tokyo]\n[agenda]\n- Sat 6 Dec 10:00–11:00 Gym\n- Reminder: call mom (due Sat 18:00)')
    const empty = renderEvent(Ask.parse(ask('a4', { context: { ...ctx, agenda: [] } })))
    expect(empty.content).toEndWith('[agenda: nothing in the next two days]')
  })
  test('adds the weather lines when the phone sent them', () => {
    const ctx = { time: 't', timezone: 'Asia/Tokyo', source: 'phone' }
    const ev = renderEvent(Ask.parse(ask('a6', { context: { ...ctx, weather: ['Now 04:30: -1°C, clear', 'Today: -3°C to 5°C'] } })))
    expect(ev.content).toBe('what is this?\n[time=t Asia/Tokyo]\n[weather]\n- Now 04:30: -1°C, clear\n- Today: -3°C to 5°C')
    expect(renderEvent(Ask.parse(ask('a7'))).content).not.toContain('weather')
    const tooMany = Array.from({ length: 11 }, (_, i) => `line ${i}`)
    expect(PhoneMessage.safeParse(ask('a8', { context: { ...ctx, weather: tooMany } })).success).toBe(false)
  })
  test('rejects an oversized agenda', () => {
    const lines = Array.from({ length: 21 }, (_, i) => `item ${i}`)
    expect(PhoneMessage.safeParse(ask('a5', { context: { time: 't', timezone: 'z', source: 'phone', agenda: lines } })).success).toBe(false)
  })
})

test('parseEnvFile', () => {
  expect(parseEnvFile('# c\nA=1\nB = "two"\n  C=\'3\'\nbad line\n')).toEqual({ A: '1', B: 'two', C: '3' })
})
