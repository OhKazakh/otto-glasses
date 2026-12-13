// Temporary photo inbox. A photo lives here only until its reply is delivered (or the TTL passes).
// "Save" is the brain's job: it copies what it needs into memory before replying.
import { writeFileSync, unlinkSync, readdirSync, statSync, existsSync } from 'fs'
import { join } from 'path'
import { MAX_IMAGE_BYTES } from '../shared/protocol'

export class Inbox {
  constructor(
    readonly dir: string,
    private ttlMs: number,
  ) {}

  // Returns the file path, or an error string. Only real JPEGs are written.
  write(id: string, base64: string): { path: string } | { error: string } {
    let buf: Buffer
    try {
      buf = Buffer.from(base64, 'base64')
    } catch {
      return { error: 'image is not base64' }
    }
    if (buf.length < 4 || buf.length > MAX_IMAGE_BYTES) return { error: 'image size out of range' }
    if (buf[0] !== 0xff || buf[1] !== 0xd8 || buf[2] !== 0xff) return { error: 'image is not a JPEG' }
    const path = join(this.dir, `${id}.jpg`)
    writeFileSync(path, buf, { mode: 0o600 })
    return { path }
  }

  remove(id: string): void {
    const path = join(this.dir, `${id}.jpg`)
    if (existsSync(path)) {
      try {
        unlinkSync(path)
      } catch {}
    }
  }

  // Deletes files older than the TTL. Returns how many were removed.
  sweep(now = Date.now()): number {
    let n = 0
    for (const name of readdirSync(this.dir)) {
      const p = join(this.dir, name)
      try {
        if (now - statSync(p).mtimeMs > this.ttlMs) {
          unlinkSync(p)
          n++
        }
      } catch {}
    }
    return n
  }

  clear(): number {
    return this.sweep(Number.POSITIVE_INFINITY)
  }
}
