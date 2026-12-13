// Memory for brains that get no file access: the files are put in the prompt, and the model asks
// for line changes that are applied here, to these four files only.
import { existsSync, lstatSync, mkdirSync, readFileSync, writeFileSync } from 'fs'
import { join } from 'path'

export const MEMORY_FILES = ['facts.md', 'people.md', 'saved.md', 'visual.md'] as const
const MAX_LINE = 500
const MAX_SHOWN = 8_000 // per file, newest kept

export interface MemoryChange {
  file: string
  old?: string | null // null: append `new`
  new?: string | null // null: remove `old`
}

// Not a symlink pointing somewhere else.
const usable = (path: string) => !existsSync(path) || lstatSync(path).isFile()

export function readMemory(dir: string): string {
  return MEMORY_FILES.map((name) => {
    const path = join(dir, name)
    const text = existsSync(path) && usable(path) ? readFileSync(path, 'utf8').trim() : ''
    return `--- ${name}\n${text ? text.slice(-MAX_SHOWN) : '(empty)'}`
  }).join('\n')
}

// Returns false if any change could not be made.
export function applyMemory(dir: string, changes: MemoryChange[]): boolean {
  let ok = true
  for (const c of changes) {
    const path = join(dir, c.file)
    const bad = (s: string | null | undefined) => s != null && (s.length > MAX_LINE || /[\r\n]/.test(s))
    if (!(MEMORY_FILES as readonly string[]).includes(c.file) || bad(c.old) || bad(c.new) || (!c.old && !c.new) || !usable(path)) {
      ok = false
      continue
    }
    const lines = existsSync(path) ? readFileSync(path, 'utf8').split('\n') : []
    while (lines.length && lines[lines.length - 1] === '') lines.pop()
    if (!c.old) {
      lines.push(c.new!)
    } else {
      const i = lines.indexOf(c.old)
      if (i < 0) {
        ok = false
        continue
      }
      if (c.new) lines[i] = c.new
      else lines.splice(i, 1)
    }
    mkdirSync(dir, { recursive: true, mode: 0o700 })
    writeFileSync(path, lines.length ? `${lines.join('\n')}\n` : '', { mode: 0o600 })
  }
  return ok
}
