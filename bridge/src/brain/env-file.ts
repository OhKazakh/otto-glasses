// Sets lines in bridge/.env, keeping the rest. The file holds keys, so it stays private.
import { chmodSync, readFileSync, writeFileSync } from 'fs'

export function setEnv(path: string, values: Record<string, string>): void {
  const lines = readFileSync(path, 'utf8').split('\n')
  while (lines.length && lines[lines.length - 1] === '') lines.pop()
  for (const [name, value] of Object.entries(values)) {
    if (/[\r\n'"]/.test(value)) throw new Error(`${name} has a quote or a line break in it`)
    const line = `${name}=${value}`
    const i = lines.findIndex((l) => l.startsWith(`${name}=`))
    if (i < 0) lines.push(line)
    else lines[i] = line
  }
  writeFileSync(path, `${lines.join('\n')}\n`, { mode: 0o600 })
  chmodSync(path, 0o600)
}
