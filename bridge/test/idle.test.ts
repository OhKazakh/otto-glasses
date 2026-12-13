import { describe, expect, test } from 'bun:test'
import { shouldClearIdle } from '../src/gateway/idle'

const H = 3600_000
describe('idle clear', () => {
  test('clears after an idle hour with new turns since the last clear', () => {
    expect(shouldClearIdle(10 * H, 8.9 * H, 1 * H, H, false)).toBe(true)
  })
  test('waits while recent, busy, disabled or already cleared', () => {
    expect(shouldClearIdle(10 * H, 9.5 * H, 1 * H, H, false)).toBe(false)
    expect(shouldClearIdle(10 * H, 8 * H, 1 * H, H, true)).toBe(false)
    expect(shouldClearIdle(10 * H, 8 * H, 1 * H, 0, false)).toBe(false)
    expect(shouldClearIdle(10 * H, 8 * H, 8.5 * H, H, false)).toBe(false)
  })
})
