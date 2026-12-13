import { describe, expect, test } from 'bun:test'
import { mkdtempSync, mkdirSync, readFileSync, utimesSync, writeFileSync, existsSync, readdirSync } from 'fs'
import { tmpdir } from 'os'
import { join } from 'path'
import { MemoryStore, pruneVisualNotes } from '../src/gateway/memory'

const at = (s: string) => new Date(s).getTime()

describe('visual notes', () => {
  const text = [
    '# Visual memory',
    '- 2026-12-05 09:00 | keys on the hallway shelf | photo: visual/20261205-0900.jpg',
    '- 2026-12-05 09:30 | parked on level B2, pillar C7 | keep',
    '- 2026-12-06 08:00 | umbrella by the door',
    'free text stays',
  ].join('\n')

  test('drops notes older than a day unless kept', () => {
    const r = pruneVisualNotes(text, at('2026-12-06T10:00:00'))
    expect(r.removed).toBe(1)
    expect(r.text).not.toContain('keys on the hallway shelf')
    expect(r.text).toContain('pillar C7')
    expect(r.text).toContain('umbrella')
    expect(r.text).toContain('free text stays')
  })

  test('keeps everything within the day', () => {
    expect(pruneVisualNotes(text, at('2026-12-05T20:00:00')).removed).toBe(0)
  })
})

describe('MemoryStore', () => {
  function setup() {
    const dir = mkdtempSync(join(tmpdir(), 'otto-mem-'))
    writeFileSync(join(dir, 'README.md'), 'readme')
    writeFileSync(join(dir, 'saved.md'), '# Saved\n- 2026-12-05 23:40, locker 42\n')
    writeFileSync(
      join(dir, 'visual.md'),
      [
        '- 2026-12-01 09:00 | keys on the shelf | photo: visual/old.jpg',
        '- 2026-12-01 09:00 | passport in the drawer | photo: visual/passport.jpg | keep',
        '- 2026-12-06 09:50 | umbrella by the door | photo: visual/new.jpg',
        '',
      ].join('\n'),
    )
    mkdirSync(join(dir, 'visual'), { recursive: true })
    const old = new Date('2026-12-01T09:00:00')
    for (const name of ['old.jpg', 'new.jpg', 'passport.jpg', 'forgotten.jpg']) {
      writeFileSync(join(dir, 'visual', name), 'x')
      utimesSync(join(dir, 'visual', name), old, old)
    }
    return dir
  }

  test('prune removes expired notes and photos, not kept ones', () => {
    const dir = setup()
    const r = new MemoryStore(dir).prune(at('2026-12-06T10:00:00'))
    expect(r).toEqual({ notes: 1, photos: 2 })
    expect(readFileSync(join(dir, 'visual.md'), 'utf8')).toContain('passport')
    expect(readdirSync(join(dir, 'visual')).sort()).toEqual(['new.jpg', 'passport.jpg'])
  })

  test('adoptPhoto copies only photos a note points at', () => {
    const dir = setup()
    const inbox = mkdtempSync(join(tmpdir(), 'otto-inbox-'))
    writeFileSync(join(inbox, 'q1.jpg'), 'jpeg')
    writeFileSync(join(dir, 'visual.md'), '- 2026-12-06 10:00 | bike at rack 3 | photo: visual/q1.jpg\n')
    const m = new MemoryStore(dir)
    expect(m.adoptPhoto('q1', join(inbox, 'q1.jpg'))).toBe(true)
    expect(readFileSync(join(dir, 'visual', 'q1.jpg'), 'utf8')).toBe('jpeg')
    writeFileSync(join(inbox, 'q2.jpg'), 'jpeg')
    expect(m.adoptPhoto('q2', join(inbox, 'q2.jpg'))).toBe(false)
    expect(m.adoptPhoto('../x', join(inbox, 'q2.jpg'))).toBe(false)
  })

  test('info lists notes and photos without contents', () => {
    const items = new MemoryStore(setup()).info()
    expect(items.map((i) => [i.name, i.count])).toEqual([
      ['saved.md', 1],
      ['visual.md', 3],
      ['photos', 4],
    ])
    expect(JSON.stringify(items)).not.toContain('locker')
  })

  test('deleteAll leaves only the README', () => {
    const dir = setup()
    expect(new MemoryStore(dir).deleteAll()).toBe(6)
    expect(readdirSync(dir)).toEqual(['README.md'])
  })
})

test("a note's own UTC offset decides when it expires", () => {
  const at = Date.parse('2026-12-06T14:00:00+09:00')
  const line = '- 2026-12-06 14:00+09:00 | keys on the shelf'
  expect(pruneVisualNotes(line, at + 23 * 3600_000).removed).toBe(0)
  expect(pruneVisualNotes(line, at + 25 * 3600_000).removed).toBe(1)
})
