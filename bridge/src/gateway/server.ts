#!/usr/bin/env bun
// Otto gateway: the always-on half of the bridge. Runs under launchd, independent of the brain.
// Listens on 127.0.0.1 (test page, shim, local phone tests) and on the Mac's Tailscale IP (the phone).
// Never binds 0.0.0.0.
import { shouldClearIdle } from './idle'
import type { Server, ServerWebSocket } from 'bun'
import { appendFileSync, existsSync, readFileSync, rmSync } from 'fs'
import { networkInterfaces } from 'os'
import { join } from 'path'
import { loadConfig, type Config } from '../shared/config'
import { Hub, type Peer } from './hub'
import { Inbox } from './inbox'
import { MemoryStore, VISUAL_TTL_MS } from './memory'

type Role = 'phone' | 'shim'
interface WsData {
  role: Role
  peerId: string
}

const HELLO_TIMEOUT_MS = 5_000
const MAX_FRAME = 4 * 1024 * 1024
const PAGE = readFileSync(join(import.meta.dir, 'page.html'), 'utf8')

export function tailscaleIPv4(interfaces = networkInterfaces()): string | null {
  for (const [name, list] of Object.entries(interfaces)) {
    // Tailscale's interface is a utun. Some ISPs and hotspots hand out the same 100.64/10 range.
    if (!name.startsWith('utun')) continue
    for (const a of list ?? []) {
      if (a.family !== 'IPv4' || a.internal) continue
      const [p0, p1] = a.address.split('.').map(Number)
      if (p0 === 100 && p1! >= 64 && p1! <= 127) return a.address // 100.64.0.0/10 (CGNAT range Tailscale uses)
    }
  }
  return null
}

export interface Gateway {
  hub: Hub
  port: number
  localUrl: string
  tailnetHost: () => string | null
  stop: () => void
}

export function startGateway(
  cfg: Config,
  opts: { quiet?: boolean; tailscale?: boolean; clearBrain?: boolean } = {},
): Gateway {
  const info = (m: string) => {
    if (!opts.quiet) process.stderr.write(`[gateway ${new Date().toISOString()}] ${m}\n`)
  }
  const latencyLog = join(cfg.stateDir, 'logs', 'latency.jsonl')
  const inbox = new Inbox(join(cfg.stateDir, 'inbox'), cfg.inboxTtlMs)
  inbox.clear() // nothing survives a gateway restart
  const memory = new MemoryStore(cfg.memoryDir)
  const prune = () => {
    try {
      const r = memory.prune()
      if (r.notes || r.photos) info(`memory: ${r.notes} visual notes and ${r.photos} photos expired`)
    } catch (e) {
      info(`memory prune failed: ${(e as Error).message}`)
    }
  }
  prune()
  const hub = new Hub({
    token: cfg.token,
    shimSecret: cfg.shimSecret,
    inbox,
    answerTtlMs: cfg.answerTtlMs,
    info,
    storage: {
      ttlHours: VISUAL_TTL_MS / 3600_000,
      adoptPhoto: (id, path) => memory.adoptPhoto(id, path),
      info: () => {
        const items = memory.info()
        if (existsSync(latencyLog)) {
          const lines = readFileSync(latencyLog, 'utf8').split('\n').filter(Boolean).length
          items.push({ name: 'timing log', kind: 'temp', count: lines, bytes: Bun.file(latencyLog).size })
        }
        return items
      },
      deleteAll: () => {
        const n = memory.deleteAll() + inbox.clear()
        rmSync(latencyLog, { force: true })
        // The brain may still have the files in its context: clear the session too.
        if (opts.clearBrain !== false) {
          try {
            Bun.spawn([join(import.meta.dir, '..', '..', '..', 'scripts', 'daily-clear.sh')], { stdout: 'ignore', stderr: 'ignore' })
          } catch {}
        }
        return n
      },
    },
    log: (rec) => {
      try {
        appendFileSync(latencyLog, JSON.stringify(rec) + '\n', { mode: 0o600 })
      } catch {}
    },
  })

  let nextPeer = 1
  const peers = new Map<string, Peer>()
  const peerFor = (ws: ServerWebSocket<WsData>): Peer => {
    let p = peers.get(ws.data.peerId)
    if (!p) {
      p = {
        id: ws.data.peerId,
        send: (msg) => ws.send(JSON.stringify(msg)),
        close: (code, reason) => ws.close(code, reason),
      }
      peers.set(p.id, p)
    }
    return p
  }

  const websocket = {
    maxPayloadLength: MAX_FRAME,
    idleTimeout: 120, // phone pings; Bun also answers protocol-level pings
    open(ws: ServerWebSocket<WsData>) {
      const peer = peerFor(ws)
      setTimeout(() => {
        const authed = ws.data.role === 'phone' ? hub.isPhone(peer.id) : true
        if (!authed && ws.readyState === 1) ws.close(4001, 'hello timeout')
      }, HELLO_TIMEOUT_MS)
    },
    message(ws: ServerWebSocket<WsData>, raw: string | Buffer) {
      const peer = peerFor(ws)
      if (ws.data.role === 'shim') hub.onShimMessage(peer, raw)
      else hub.onPhoneMessage(peer, raw)
    },
    close(ws: ServerWebSocket<WsData>) {
      const peer = peerFor(ws)
      if (ws.data.role === 'shim') hub.onShimClose(peer)
      else hub.onPhoneClose(peer)
      peers.delete(peer.id)
    },
  }

  // Checked against the bound port at request time (tests bind port 0).
  const isLocalHost = (host: string) => new RegExp(`^(localhost|127\\.0\\.0\\.1):${local.port}$`, 'i').test(host)
  const isLocalOrigin = (o: string) => o === `http://localhost:${local.port}` || o === `http://127.0.0.1:${local.port}`

  // Loopback listener: test page, shim, health. Host must be loopback (blocks DNS rebinding);
  // browsers may only connect from our own page's origin.
  const local = Bun.serve<WsData>({
    hostname: '127.0.0.1',
    port: cfg.port,
    fetch(req: Request, server: Server<WsData>) {
      const url = new URL(req.url)
      const origin = req.headers.get('origin')
      if (!isLocalHost(req.headers.get('host') ?? '')) return new Response('forbidden', { status: 403 })
      if (origin && !isLocalOrigin(origin)) return new Response('forbidden', { status: 403 })
      if (url.pathname === '/ws') {
        return server.upgrade(req, { data: { role: 'phone', peerId: `p${nextPeer++}` } })
          ? undefined
          : new Response('upgrade failed', { status: 400 })
      }
      if (url.pathname === '/shim') {
        if (origin) return new Response('forbidden', { status: 403 })
        return server.upgrade(req, { data: { role: 'shim', peerId: `s${nextPeer++}` } })
          ? undefined
          : new Response('upgrade failed', { status: 400 })
      }
      if (req.method !== 'GET') return new Response('not found', { status: 404 })
      if (url.pathname === '/') {
        // Token is injected server-side; this page is only reachable on loopback with a loopback Host.
        const html = PAGE.replace('__OTTO_TOKEN__', cfg.token)
        return new Response(html, {
          headers: {
            'content-type': 'text/html; charset=utf-8',
            'cache-control': 'no-store',
            'content-security-policy': "default-src 'self'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; img-src 'self' blob: data:; connect-src 'self'; frame-ancestors 'none'",
          },
        })
      }
      if (url.pathname === '/health') {
        return Response.json({
          ok: true,
          brain: hub.brainUp ? 'up' : 'down',
          phones: hub.phoneCount,
          tailnet: tailnetHostname,
        })
      }
      return new Response('not found', { status: 404 })
    },
    websocket,
  })

  // Tailnet listener: the phone only. No browsers (any Origin is refused), no shim, no page.
  let tailnet: Server<WsData> | null = null
  let tailnetHostname: string | null = null
  const bindTailnet = () => {
    const ip = tailscaleIPv4()
    if (ip === tailnetHostname) return
    if (tailnet) {
      tailnet.stop(true)
      tailnet = null
      tailnetHostname = null
      info('tailscale address went away; tailnet listener stopped')
    }
    if (!ip) return
    try {
      tailnet = Bun.serve<WsData>({
        hostname: ip,
        port: cfg.port,
        fetch(req: Request, server: Server<WsData>) {
          if (req.headers.has('origin')) return new Response('forbidden', { status: 403 })
          if (new URL(req.url).pathname !== '/ws') return new Response('not found', { status: 404 })
          return server.upgrade(req, { data: { role: 'phone', peerId: `p${nextPeer++}` } })
            ? undefined
            : new Response('upgrade failed', { status: 400 })
        },
        websocket,
      })
      tailnetHostname = ip
      info(`listening on tailnet ws://${ip}:${cfg.port}/ws`)
    } catch (e) {
      info(`could not bind ${ip}:${cfg.port}: ${(e as Error).message}`)
    }
  }
  const useTailscale = opts.tailscale ?? cfg.bindTailscale
  if (useTailscale) bindTailnet()
  const tailnetTimer = useTailscale ? setInterval(bindTailnet, 30_000) : null
  const tickTimer = setInterval(() => hub.tick(), 15_000)
  const pruneTimer = setInterval(prune, 10 * 60_000)
  let lastClearAt = Date.now()
  const idleTimer = setInterval(() => {
    if (opts.clearBrain === false || !shouldClearIdle(Date.now(), hub.lastBrainAt, lastClearAt, cfg.idleClearMs, hub.busy)) return
    lastClearAt = Date.now()
    info('brain idle: clearing its context')
    try {
      Bun.spawn([join(import.meta.dir, '..', '..', '..', 'scripts', 'daily-clear.sh')], { stdout: 'ignore', stderr: 'ignore' })
    } catch {}
  }, 5 * 60_000)

  info(`listening on http://127.0.0.1:${local.port} (test page) and ws://127.0.0.1:${local.port}/ws`)
  if (useTailscale && !tailnetHostname) info('no Tailscale address yet; phone access is loopback-only until Tailscale is up')

  return {
    hub,
    port: local.port!,
    localUrl: `http://127.0.0.1:${local.port}`,
    tailnetHost: () => tailnetHostname,
    stop: () => {
      clearInterval(tickTimer)
      clearInterval(pruneTimer)
      clearInterval(idleTimer)
      if (tailnetTimer) clearInterval(tailnetTimer)
      tailnet?.stop(true)
      local.stop(true)
    },
  }
}

if (import.meta.main) {
  const cfg = loadConfig()
  const gw = startGateway(cfg)
  const shutdown = () => {
    gw.stop()
    process.exit(0)
  }
  process.on('SIGINT', shutdown)
  process.on('SIGTERM', shutdown)
}
