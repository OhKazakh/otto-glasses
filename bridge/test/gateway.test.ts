import { afterAll, beforeAll, describe, expect, test } from 'bun:test'
import { mkdirSync, readdirSync, writeFileSync } from 'fs'
import { connect } from 'net'
import { join } from 'path'
import { startGateway, tailscaleIPv4, type Gateway } from '../src/gateway/server'
import { SHIM_SECRET, TOKEN, WsClient, ask, testConfig } from './helpers'

let gw: Gateway
let wsUrl: string
const cfg = testConfig()

beforeAll(() => {
  mkdirSync(cfg.memoryDir, { recursive: true })
  writeFileSync(join(cfg.memoryDir, 'README.md'), 'readme')
  writeFileSync(join(cfg.memoryDir, 'saved.md'), '- 2026-12-05 23:40, locker 42\n')
  gw = startGateway(cfg, { quiet: true, tailscale: false, clearBrain: false })
  wsUrl = `ws://127.0.0.1:${gw.port}/ws`
})
afterAll(() => gw.stop())

// Raw HTTP so we control Host and Origin exactly, like a browser or a DNS-rebinding page would.
function rawGet(path: string, headers: Record<string, string>): Promise<number> {
  return new Promise((resolve, reject) => {
    const s = connect(gw.port, '127.0.0.1', () => {
      const lines = [`GET ${path} HTTP/1.1`, ...Object.entries(headers).map(([k, v]) => `${k}: ${v}`), 'Connection: close', '', '']
      s.write(lines.join('\r\n'))
    })
    let buf = ''
    s.on('data', (d) => (buf += d.toString()))
    s.on('end', () => resolve(Number(/^HTTP\/1\.1 (\d{3})/.exec(buf)?.[1] ?? 0)))
    s.on('error', reject)
  })
}

describe('http rules', () => {
  test('test page is served on loopback with the token injected', async () => {
    const res = await fetch(`http://127.0.0.1:${gw.port}/`)
    expect(res.status).toBe(200)
    const html = await res.text()
    expect(html).toContain(TOKEN)
    expect(html).not.toContain('__OTTO_TOKEN__')
    expect(res.headers.get('content-security-policy')).toContain("frame-ancestors 'none'")
  })
  test('a foreign Host header is refused (DNS rebinding)', async () => {
    expect(await rawGet('/', { Host: `evil.example:${gw.port}` })).toBe(403)
    expect(await rawGet('/', { Host: `localhost:${gw.port}` })).toBe(200)
  })
  test('a foreign Origin is refused', async () => {
    expect(await rawGet('/health', { Host: `127.0.0.1:${gw.port}`, Origin: 'https://evil.example' })).toBe(403)
    expect(await rawGet('/health', { Host: `127.0.0.1:${gw.port}`, Origin: `http://localhost:${gw.port}` })).toBe(200)
  })
  test('health reports brain state', async () => {
    const h = await (await fetch(`http://127.0.0.1:${gw.port}/health`)).json()
    expect(h).toMatchObject({ ok: true, brain: 'down' })
  })
  test('unknown paths 404', async () => {
    expect((await fetch(`http://127.0.0.1:${gw.port}/nope`)).status).toBe(404)
  })
})

describe('websockets', () => {
  test('a browser on another origin cannot open the phone socket', async () => {
    const c = new WsClient(wsUrl, { Origin: 'https://evil.example' })
    await expect(c.opened).rejects.toThrow()
  })
  test('the shim socket refuses any Origin, even our own', async () => {
    const c = new WsClient(`ws://127.0.0.1:${gw.port}/shim`, { Origin: `http://127.0.0.1:${gw.port}` })
    await expect(c.opened).rejects.toThrow()
  })
  test('a bad token is closed with 4001', async () => {
    const c = new WsClient(wsUrl)
    await c.opened
    c.send({ type: 'hello', token: 'not-the-right-token-at-all' })
    expect((await c.waitClosed())?.code).toBe(4001)
  })
  test('full round trip: phone ask -> shim event -> shim reply -> phone', async () => {
    const shim = new WsClient(`ws://127.0.0.1:${gw.port}/shim`)
    await shim.opened
    shim.send({ type: 'shim_hello', secret: SHIM_SECRET })
    await shim.waitFor((m) => m.type === 'shim_ok')

    const phone = new WsClient(wsUrl)
    await phone.opened
    phone.send({ type: 'hello', token: TOKEN, device: 'test' })
    expect(await phone.waitFor((m) => m.type === 'hello_ok')).toMatchObject({ brain: 'up' })

    phone.send(ask('rt1'))
    const ev = await shim.waitFor((m) => m.type === 'event')
    expect(ev.meta.id).toBe('rt1')
    shim.send({ type: 'reply', id: 'rt1', speak: 'Round trip works.', lang: 'en' })
    expect(await phone.waitFor((m) => m.type === 'reply')).toMatchObject({ id: 'rt1', speak: 'Round trip works.' })
    expect(await shim.waitFor((m) => m.type === 'reply_ack')).toMatchObject({ delivered: true })

    shim.close()
    expect(await phone.waitFor((m) => m.type === 'brain' && m.state === 'down')).toBeTruthy()
    phone.close()
  })
  test('storage lists counts without contents, and delete needs confirmed: true', async () => {
    const phone = new WsClient(wsUrl)
    await phone.opened
    phone.send({ type: 'hello', token: TOKEN, device: 'test' })
    await phone.waitFor((m) => m.type === 'hello_ok')

    phone.send({ type: 'storage' })
    const info = await phone.waitFor((m) => m.type === 'storage_info')
    expect(info.items).toContainEqual(expect.objectContaining({ name: 'saved.md', kind: 'notes', count: 1 }))
    expect(JSON.stringify(info)).not.toContain('locker')
    expect(info.visual_ttl_hours).toBe(24)

    phone.send({ type: 'storage_delete', what: 'all' })
    expect(await phone.waitFor((m) => m.type === 'error')).toMatchObject({ code: 'bad_message' })
    expect(readdirSync(cfg.memoryDir)).toContain('saved.md')

    phone.send({ type: 'storage_delete', what: 'all', confirmed: true })
    const after = await phone.waitFor((m) => m.type === 'storage_info' && m.deleted !== undefined)
    expect(after.deleted).toBe(1)
    expect(after.items.filter((i: any) => i.kind !== 'temp')).toEqual([])
    expect(readdirSync(cfg.memoryDir)).toEqual(['README.md'])
    phone.close()
  })
})

test('tailscale detection returns a CGNAT address or null', () => {
  const ip = tailscaleIPv4()
  if (ip) expect(ip).toMatch(/^100\.(6[4-9]|[7-9]\d|1[01]\d|12[0-7])\./)
  else expect(ip).toBeNull()
})

test('only a utun interface counts as Tailscale', () => {
  const address = (ip: string) => [{ family: 'IPv4', internal: false, address: ip }] as any
  expect(tailscaleIPv4({ en0: address('100.72.0.9') })).toBeNull()
  expect(tailscaleIPv4({ en0: address('100.72.0.9'), utun4: address('100.101.1.2') })).toBe('100.101.1.2')
})
