import { mkdtempSync, writeFileSync } from 'fs'
import { tmpdir } from 'os'
import { join } from 'path'
import { mkdirSync } from 'fs'
import type { Config } from '../src/shared/config'
import type { Peer } from '../src/gateway/hub'

// Smallest valid-looking JPEG header plus padding; the inbox only checks the magic bytes.
export const JPEG_B64 = Buffer.from([0xff, 0xd8, 0xff, 0xe0, 0, 0x10, 0x4a, 0x46, 0x49, 0x46, 0, 1, 0xff, 0xd9]).toString('base64')
export const PNG_B64 = Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]).toString('base64')

export const TOKEN = 'test-token-0123456789abcdef'
export const SHIM_SECRET = 'test-shim-secret-0123456789'

export function tempState(): string {
  const dir = mkdtempSync(join(tmpdir(), 'otto-test-'))
  mkdirSync(join(dir, 'inbox'), { recursive: true })
  mkdirSync(join(dir, 'logs'), { recursive: true })
  return dir
}

export function testConfig(stateDir = tempState()): Config {
  return {
    token: TOKEN,
    shimSecret: SHIM_SECRET,
    port: 0,
    bindTailscale: false,
    stateDir,
    memoryDir: join(stateDir, 'memory'),
    inboxTtlMs: 60_000,
    queueMax: 3,
    queueTtlMs: 60_000,
    idleClearMs: 0,
    brain: 'claude',
    brainTimeoutMs: 5_000,
  }
}

export function writeEnv(dir: string, port: number): string {
  const path = join(dir, '.env')
  writeFileSync(path, `OTTO_TOKEN=${TOKEN}\nOTTO_SHIM_SECRET=${SHIM_SECRET}\nOTTO_PORT=${port}\nOTTO_STATE_DIR=${dir}\nOTTO_MEMORY_DIR=${join(dir, 'memory')}\n`)
  return path
}

export function ask(id: string, extra: Record<string, unknown> = {}) {
  return {
    type: 'ask',
    id,
    text: 'what is this?',
    lang: 'en',
    context: { time: '2026-12-05T14:03:00+09:00', timezone: 'Asia/Tokyo', source: 'glasses' },
    ...extra,
  }
}

// In-memory peer for hub tests.
export class FakePeer implements Peer {
  sent: any[] = []
  closed: { code: number; reason: string } | null = null
  constructor(readonly id: string) {}
  send(msg: object) {
    this.sent.push(msg)
  }
  close(code: number, reason: string) {
    this.closed = { code, reason }
  }
  last(type?: string) {
    const list = type ? this.sent.filter((m) => m.type === type) : this.sent
    return list[list.length - 1]
  }
  of(type: string) {
    return this.sent.filter((m) => m.type === type)
  }
}

// Real WebSocket client that records messages and can wait for one.
export class WsClient {
  msgs: any[] = []
  closed: { code: number; reason: string } | null = null
  private waiters: { pred: (m: any) => boolean; resolve: (m: any) => void }[] = []
  ws: WebSocket
  opened: Promise<void>
  constructor(url: string, headers?: Record<string, string>) {
    this.ws = new WebSocket(url, headers ? ({ headers } as any) : undefined)
    this.opened = new Promise((resolve, reject) => {
      this.ws.onopen = () => resolve()
      this.ws.onerror = () => reject(new Error('ws error'))
    })
    this.ws.onmessage = (e) => {
      const m = JSON.parse(String(e.data))
      this.msgs.push(m)
      this.waiters = this.waiters.filter((w) => (w.pred(m) ? (w.resolve(m), false) : true))
    }
    this.ws.onclose = (e) => {
      this.closed = { code: e.code, reason: e.reason }
    }
  }
  send(m: object) {
    this.ws.send(JSON.stringify(m))
  }
  waitFor(pred: (m: any) => boolean, ms = 3000): Promise<any> {
    const hit = this.msgs.find(pred)
    if (hit) return Promise.resolve(hit)
    return new Promise((resolve, reject) => {
      const t = setTimeout(() => reject(new Error('timed out waiting for message')), ms)
      this.waiters.push({ pred, resolve: (m) => (clearTimeout(t), resolve(m)) })
    })
  }
  async waitClosed(ms = 3000) {
    const t0 = Date.now()
    while (!this.closed && Date.now() - t0 < ms) await Bun.sleep(10)
    return this.closed
  }
  close() {
    this.ws.close()
  }
}
