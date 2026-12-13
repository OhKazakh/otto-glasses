// What a brain has to answer with, and turning that into the reply the phone understands.
import { z } from 'zod'
import { Action, ActionType, Lang, ReplyBody } from '../shared/protocol'
import { MEMORY_FILES, type MemoryChange } from './memory-files'

// Structured output wants every property required, so optional ones are nullable.
const text = { type: ['string', 'null'] }
const object = (properties: Record<string, object>) => ({
  type: 'object',
  properties,
  required: Object.keys(properties),
  additionalProperties: false,
})

export const ANSWER_SCHEMA = object({
  speak: { type: 'string' },
  lang: { type: 'string', enum: Lang.options },
  card: text,
  actions: {
    type: 'array',
    items: object({
      type: { type: 'string', enum: ActionType.options },
      params: object({
        title: text, due: text, start: text, end: text, location: text, url: text, name: text,
        phone: text, email: text, company: text, seconds: { type: ['number', 'null'] },
        label: text, query: text, reason: text,
      }),
      confirm: { type: 'boolean' },
    }),
  },
  memory: {
    type: 'array',
    items: object({ file: { type: 'string', enum: MEMORY_FILES }, old: text, new: text }),
  },
})

// Looser than the schema, for models that only roughly follow it.
const Answer = z.object({
  speak: z.string().min(1),
  lang: z.string().nullish(),
  card: z.string().nullish(),
  actions: z.array(z.unknown()).nullish(),
  memory: z.array(z.object({ file: z.string(), old: z.string().nullish(), new: z.string().nullish() })).max(20).nullish(),
})

const withoutNulls = (o: object) => Object.fromEntries(Object.entries(o).filter(([, v]) => v !== null))

// Throws if there is nothing to say. Malformed actions are dropped.
export function parseAnswer(raw: string, ask: { id: string; lang: string }): { reply: ReplyBody; memory: MemoryChange[] } {
  const json = raw.trim().replace(/^```(?:json)?\s*|\s*```$/g, '')
  const a = Answer.parse(JSON.parse(json))
  const actions = (a.actions ?? [])
    .flatMap((item: any) => {
      const r = Action.safeParse(item && { ...withoutNulls(item), params: withoutNulls(item.params ?? {}) })
      return r.success ? [r.data] : []
    })
    .slice(0, 8)
  const reply = ReplyBody.parse({
    id: ask.id,
    speak: a.speak.slice(0, 2000),
    lang: Lang.safeParse(a.lang).data ?? ask.lang,
    ...(a.card ? { card: a.card.slice(0, 80) } : {}),
    ...(actions.length ? { actions } : {}),
  })
  return { reply, memory: a.memory ?? [] }
}
