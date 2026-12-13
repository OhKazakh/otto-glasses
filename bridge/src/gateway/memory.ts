// Otto's memory on the Mac (brain/memory): the 24-hour expiry for visual notes and photos,
// and what the phone's storage view lists and deletes. The brain writes these files; the
// gateway only reads, prunes and deletes them.
import { copyFileSync, existsSync, mkdirSync, readdirSync, readFileSync, rmSync, statSync, writeFileSync } from 'fs'
import { join } from 'path'

export const VISUAL_TTL_MS = 24 * 3600_000

export interface StorageItem {
  name: string
  kind: 'notes' | 'photos' | 'temp'
  count: number
  bytes: number
}

// A visual note: "- 2026-12-06 00:10 | keys on the hallway shelf | photo: visual/<question id>.jpg | keep"
// The brain writes only the line; the gateway copies the photo when the reply goes out.
const NOTE = /^- (\d{4}-\d{2}-\d{2}) (\d{2}:\d{2})(Z|[+-]\d{2}:\d{2})?/

// Drops notes older than the TTL unless they end in "| keep". The offset is the phone's, so a
// note stays right while travelling; without one the time is read as the Mac's.
export function pruneVisualNotes(text: string, now: number, ttlMs = VISUAL_TTL_MS): { text: string; removed: number } {
  let removed = 0
  const kept = text.split('\n').filter((line) => {
    const m = NOTE.exec(line)
    if (!m) return true
    if (/\|\s*keep\s*$/i.test(line)) return true
    const at = new Date(`${m[1]}T${m[2]}:00${m[3] ?? ''}`).getTime()
    if (Number.isNaN(at) || now - at <= ttlMs) return true
    removed++
    return false
  })
  return { text: kept.join('\n'), removed }
}

export class MemoryStore {
  constructor(readonly dir: string) {}

  private get visualDir() {
    return join(this.dir, 'visual')
  }

  private notes(): string {
    const file = join(this.dir, 'visual.md')
    return existsSync(file) ? readFileSync(file, 'utf8') : ''
  }

  // Called when a question's reply goes out: if the brain wrote a note pointing at
  // visual/<id>.jpg, the photo moves from the inbox into memory. Returns true if copied.
  adoptPhoto(id: string, inboxPath: string): boolean {
    if (!/^[A-Za-z0-9_-]{1,64}$/.test(id) || !existsSync(inboxPath)) return false
    if (!this.notes().includes(`visual/${id}.jpg`)) return false
    mkdirSync(this.visualDir, { recursive: true, mode: 0o700 })
    copyFileSync(inboxPath, join(this.visualDir, `${id}.jpg`))
    return true
  }

  // Expired notes out of visual.md; then any photo no remaining note points at
  // (expired, or the wearer said "forget that").
  prune(now = Date.now()): { notes: number; photos: number } {
    let notes = 0
    let photos = 0
    const file = join(this.dir, 'visual.md')
    if (existsSync(file)) {
      const before = readFileSync(file, 'utf8')
      const r = pruneVisualNotes(before, now)
      if (r.removed > 0) writeFileSync(file, r.text, { mode: 0o600 })
      notes = r.removed
    }
    if (existsSync(this.visualDir)) {
      const notes = this.notes()
      for (const name of readdirSync(this.visualDir)) {
        const p = join(this.visualDir, name)
        try {
          // A minute's grace: the note may be written just after the photo lands.
          if (statSync(p).isFile() && !notes.includes(`visual/${name}`) && now - statSync(p).mtimeMs > 60_000) {
            rmSync(p)
            photos++
          }
        } catch {}
      }
    }
    return { notes, photos }
  }

  info(): StorageItem[] {
    const items: StorageItem[] = []
    if (!existsSync(this.dir)) return items
    for (const name of readdirSync(this.dir).sort()) {
      if (!name.endsWith('.md') || name === 'README.md') continue
      const p = join(this.dir, name)
      const text = readFileSync(p, 'utf8')
      // Any written line is an entry ("Label: value", dated or bulleted); headings aren't.
      const count = text.split('\n').filter((l) => l.trim() && !l.trim().startsWith('#')).length
      items.push({ name, kind: 'notes', count, bytes: statSync(p).size })
    }
    const photos = this.photos()
    if (photos.count > 0) items.push({ name: 'photos', kind: 'photos', ...photos })
    return items
  }

  private photos(): { count: number; bytes: number } {
    let count = 0
    let bytes = 0
    const walk = (d: string) => {
      if (!existsSync(d)) return
      for (const name of readdirSync(d)) {
        const p = join(d, name)
        const st = statSync(p)
        if (st.isDirectory()) walk(p)
        else if (/\.(jpe?g|png|heic)$/i.test(name)) {
          count++
          bytes += st.size
        }
      }
    }
    walk(this.visualDir)
    return { count, bytes }
  }

  // Everything except the README. Returns how many files were removed.
  deleteAll(): number {
    if (!existsSync(this.dir)) return 0
    let n = 0
    for (const name of readdirSync(this.dir)) {
      if (name === 'README.md') continue
      const p = join(this.dir, name)
      n += statSync(p).isDirectory() ? countFiles(p) : 1
      rmSync(p, { recursive: true, force: true })
    }
    mkdirSync(this.dir, { recursive: true })
    return n
  }
}

function countFiles(d: string): number {
  let n = 0
  for (const name of readdirSync(d)) {
    const p = join(d, name)
    n += statSync(p).isDirectory() ? countFiles(p) : 1
  }
  return n
}
