// After a quiet hour the prompt cache has expired anyway, so the next question would re-send the
// whole day's conversation at full price. Clearing first makes that next question start small.
// Long-term memory lives in files, so nothing the wearer saved is lost.
export function shouldClearIdle(now: number, lastBrainAt: number, lastClearAt: number, idleMs: number, busy: boolean): boolean {
  if (idleMs <= 0 || busy) return false
  if (lastBrainAt <= lastClearAt) return false // nothing new since the last clear
  return now - lastBrainAt >= idleMs
}
