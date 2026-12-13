// Any OpenAI-compatible API as the brain. The model gets no tools at all: it reads the question,
// the photo and the memory, and returns the answer. The API keeps nothing between calls, so the
// recent turns are held here, in memory only.
import { readFileSync } from 'fs'
import { apiHeaders } from './apis'
import { TurnTimeout, type Provider, type Turn, type TurnResult } from './provider'

const KEEP_TURNS = 10

type Part = { type: 'text'; text: string } | { type: 'image_url'; image_url: { url: string } }
type Message = { role: 'system' | 'user' | 'assistant'; content: string | Part[] }

// Only the newest photo stays: it is what a follow-up question is about.
function withoutPhotos(m: Message): Message {
  if (typeof m.content === 'string') return m
  return { ...m, content: m.content.map((p) => (p.type === 'text' ? p.text : '[an earlier photo]')).join('\n') }
}

export function apiProvider(o: { name: string; url: string; model: string; key?: string }): Provider {
  let history: Message[] = []
  let useSchema = true

  return {
    resendsInstructions: true,
    note: 'You have no web search. For prices, news, opening hours or anything else live, say you can\'t check it.',

    async run(turn: Turn): Promise<TurnResult> {
      if (turn.session === null) history = []
      const user: Message = {
        role: 'user',
        content: turn.image
          ? [
              { type: 'text', text: turn.prompt },
              { type: 'image_url', image_url: { url: `data:image/jpeg;base64,${readFileSync(turn.image).toString('base64')}` } },
            ]
          : turn.prompt,
      }
      const system: Message = {
        role: 'system',
        content: `${turn.instructions}\n\nThe JSON schema of your answer:\n${JSON.stringify(turn.schema)}`,
      }
      const signal = AbortSignal.timeout(turn.timeoutMs)
      const call = (schema: boolean) =>
        fetch(`${o.url.replace(/\/+$/, '')}/chat/completions`, {
          method: 'POST',
          headers: { 'content-type': 'application/json', ...apiHeaders(o.name, o.key) },
          body: JSON.stringify({
            model: o.model,
            messages: [system, ...(turn.image ? history.map(withoutPhotos) : history), user],
            ...(schema ? { response_format: { type: 'json_schema', json_schema: { name: 'reply', strict: true, schema: turn.schema } } } : {}),
          }),
          redirect: 'error', // never carry the key to another address
          signal,
        })

      try {
        let res = await call(useSchema)
        // Not every API or model takes a schema. It is in the instructions as well.
        if (useSchema && (res.status === 400 || res.status === 422)) {
          res = await call(false)
          if (res.ok) useSchema = false
        }
        const body = await res.text()
        if (!res.ok) throw new Error(`${o.name} answered ${res.status}: ${hide(body.slice(0, 300), o.key)}`)
        const text = JSON.parse(body)?.choices?.[0]?.message?.content
        if (typeof text !== 'string' || !text) throw new Error(`${o.name} sent no answer`)
        history = [...(turn.image ? history.map(withoutPhotos) : history), user, { role: 'assistant' as const, content: text }].slice(-2 * KEEP_TURNS)
        return { text, session: 'api' }
      } catch (e) {
        if (signal.aborted) throw new TurnTimeout()
        throw e
      }
    },

    forget(): void {
      history = []
    },
  }
}

const hide = (s: string, key?: string) => (key ? s.replaceAll(key, '***') : s)
