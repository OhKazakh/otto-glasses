#!/usr/bin/env bun
// Otto's Gmail tools for the brain (stdio MCP server), personal account only.
// Read, search and draft are allowed in brain settings; sending a draft is not, so Claude Code
// asks first and the question goes to the phone (voice yes, nod or tap).
import { Server } from '@modelcontextprotocol/sdk/server/index.js'
import { StdioServerTransport } from '@modelcontextprotocol/sdk/server/stdio.js'
import { CallToolRequestSchema, ListToolsRequestSchema } from '@modelcontextprotocol/sdk/types.js'
import { z } from 'zod'
import { Gmail, gmailSettings } from './google'
import { bodyText, buildRaw, draftMismatch, header, summary, validAddresses, type GmailMessage } from './mail'

const TOOLS = [
  {
    name: 'gmail_search',
    description: 'Search the wearer\'s personal Gmail. Gmail search syntax (e.g. "is:unread newer_than:1d", "from:mom"). Returns sender, subject, date and a snippet.',
    inputSchema: {
      type: 'object',
      properties: { query: { type: 'string' }, max: { type: 'number', description: '1-10, default 5' } },
      required: ['query'],
    },
  },
  {
    name: 'gmail_read',
    description: 'Read one message (plain text, quoted parts dropped, cut at 4000 characters).',
    inputSchema: { type: 'object', properties: { id: { type: 'string' } }, required: ['id'] },
  },
  {
    name: 'gmail_draft',
    description: 'Create a draft (not sent). For a reply, pass reply_to_id. Read the draft back to the wearer before sending.',
    inputSchema: {
      type: 'object',
      properties: {
        to: { type: 'string' },
        subject: { type: 'string' },
        body: { type: 'string' },
        reply_to_id: { type: 'string', description: 'Message id being answered (keeps the thread).' },
      },
      required: ['to', 'subject', 'body'],
    },
  },
  {
    name: 'gmail_send_draft',
    description: 'Send a draft created with gmail_draft. Only after the wearer said yes to the read-back. Pass the draft\'s own to and subject: the wearer is shown them before it goes.',
    inputSchema: {
      type: 'object',
      properties: { draft_id: { type: 'string' }, to: { type: 'string' }, subject: { type: 'string' } },
      required: ['draft_id', 'to', 'subject'],
    },
  },
]

const Search = z.object({ query: z.string().min(1).max(300), max: z.number().int().min(1).max(10).default(5) })
const Read = z.object({ id: z.string().regex(/^[A-Za-z0-9]{6,64}$/) })
const Draft = z.object({
  to: z.string().max(500).refine(validAddresses, 'not a valid address list'),
  subject: z.string().max(300),
  body: z.string().min(1).max(10_000),
  reply_to_id: z.string().regex(/^[A-Za-z0-9]{6,64}$/).optional(),
})
const Send = z.object({
  draft_id: z.string().regex(/^[A-Za-z0-9_-]{6,128}$/),
  to: z.string().max(500),
  subject: z.string().max(300),
})

const settings = gmailSettings()
const gmail = 'missing' in settings ? null : new Gmail(settings)

const text = (t: unknown) => ({ content: [{ type: 'text', text: typeof t === 'string' ? t : JSON.stringify(t) }] })
const fail = (t: string) => ({ ...text(t), isError: true })

async function run(name: string, args: unknown) {
  if (!gmail) return fail(`Gmail isn't set up (${(settings as { missing: string }).missing} missing in bridge/.env). See docs/email.md.`)
  switch (name) {
    case 'gmail_search': {
      const a = Search.parse(args)
      const list = await gmail.call<{ messages?: { id: string }[] }>(`/messages?${new URLSearchParams({ q: a.query, maxResults: String(a.max) })}`)
      const out = []
      for (const m of list.messages ?? []) {
        const full = await gmail.call<GmailMessage>(`/messages/${m.id}?format=metadata&metadataHeaders=From&metadataHeaders=Subject&metadataHeaders=Date`)
        out.push(summary(full))
      }
      return text(out.length ? out : 'No messages match.')
    }
    case 'gmail_read': {
      const a = Read.parse(args)
      const m = await gmail.call<GmailMessage>(`/messages/${a.id}?format=full`)
      return text({ ...summary(m), to: header(m.payload, 'To'), body: bodyText(m.payload) })
    }
    case 'gmail_draft': {
      const a = Draft.parse(args)
      let threadId: string | undefined
      let inReplyTo: string | undefined
      let references: string | undefined
      if (a.reply_to_id) {
        const orig = await gmail.call<GmailMessage>(`/messages/${a.reply_to_id}?format=metadata&metadataHeaders=Message-ID&metadataHeaders=References`)
        threadId = orig.threadId
        inReplyTo = header(orig.payload, 'Message-ID') || undefined
        references = [header(orig.payload, 'References'), inReplyTo].filter(Boolean).join(' ') || undefined
      }
      const raw = buildRaw({ to: a.to, subject: a.subject, body: a.body, inReplyTo, references })
      const d = await gmail.call<{ id: string }>('/drafts', { method: 'POST', body: JSON.stringify({ message: { raw, threadId } }) })
      return text({ draft_id: d.id, to: a.to, subject: a.subject, note: 'Draft saved, not sent. Read it back and ask before sending.' })
    }
    case 'gmail_send_draft': {
      const a = Send.parse(args)
      const draft = await gmail.call<{ message: GmailMessage }>(`/drafts/${a.draft_id}?format=full`)
      const problem = draftMismatch(draft.message.payload, a.to, a.subject)
      if (problem) return fail(`${problem} Nothing was sent.`)
      const sent = await gmail.call<{ id: string }>('/drafts/send', { method: 'POST', body: JSON.stringify({ id: a.draft_id }) })
      return text({ sent: true, message_id: sent.id })
    }
  }
  return fail(`unknown tool ${name}`)
}

const mcp = new Server({ name: 'gmail', version: '0.1.0' }, { capabilities: { tools: {} } })
mcp.setRequestHandler(ListToolsRequestSchema, async () => ({ tools: TOOLS }))
mcp.setRequestHandler(CallToolRequestSchema, async (req) => {
  try {
    return await run(req.params.name, req.params.arguments ?? {})
  } catch (e) {
    return fail(e instanceof z.ZodError ? `bad arguments: ${e.issues[0]?.message}` : (e as Error).message)
  }
})
await mcp.connect(new StdioServerTransport())
