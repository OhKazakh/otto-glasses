// Pure Gmail helpers (no network): reading messages and building drafts. Tested in test/gmail.test.ts.

export interface GmailHeader {
  name: string
  value: string
}
export interface GmailPart {
  mimeType?: string
  headers?: GmailHeader[]
  body?: { data?: string; size?: number }
  parts?: GmailPart[]
}
export interface GmailMessage {
  id: string
  threadId?: string
  snippet?: string
  payload?: GmailPart
}

export const MAX_BODY_CHARS = 4000

export function header(part: GmailPart | undefined, name: string): string {
  const h = part?.headers?.find((x) => x.name.toLowerCase() === name.toLowerCase())
  return h?.value ?? ''
}

export function decodeBase64Url(data: string): string {
  return Buffer.from(data.replace(/-/g, '+').replace(/_/g, '/'), 'base64').toString('utf8')
}

// The readable text of a message: text/plain if there is one, else text/html stripped of tags.
export function bodyText(part: GmailPart | undefined): string {
  if (!part) return ''
  const plain = findPart(part, 'text/plain')
  if (plain?.body?.data) return tidy(decodeBase64Url(plain.body.data))
  const html = findPart(part, 'text/html')
  if (html?.body?.data) return tidy(htmlToText(decodeBase64Url(html.body.data)))
  return ''
}

function findPart(part: GmailPart, mime: string): GmailPart | undefined {
  if (part.mimeType === mime && part.body?.data) return part
  for (const p of part.parts ?? []) {
    const found = findPart(p, mime)
    if (found) return found
  }
  return undefined
}

export function htmlToText(html: string): string {
  return html
    .replace(/<(script|style)[\s\S]*?<\/\1>/gi, ' ')
    .replace(/<br\s*\/?>|<\/p>|<\/div>|<\/li>/gi, '\n')
    .replace(/<[^>]+>/g, ' ')
    .replace(/&nbsp;/g, ' ')
    .replace(/&lt;/g, '<')
    .replace(/&gt;/g, '>')
    .replace(/&quot;/g, '"')
    .replace(/&#39;/g, "'")
    .replace(/&amp;/g, '&') // last, so "&amp;lt;" stays the text "&lt;"
}

function tidy(text: string): string {
  const t = text
    .replace(/\r/g, '')
    .split('\n')
    // Quoted earlier messages add nothing when read aloud.
    .filter((l) => !l.startsWith('>'))
    .join('\n')
    .replace(/[ \t]+/g, ' ')
    .replace(/\n{3,}/g, '\n\n')
    .trim()
  return t.length > MAX_BODY_CHARS ? `${t.slice(0, MAX_BODY_CHARS)}… (cut)` : t
}

export function summary(m: GmailMessage) {
  return {
    id: m.id,
    from: header(m.payload, 'From'),
    subject: header(m.payload, 'Subject'),
    date: header(m.payload, 'Date'),
    snippet: m.snippet ?? '',
  }
}

// A header value with no way to start a new header (no CR/LF), and a valid-looking address list.
export function cleanHeader(value: string): string {
  return value.replace(/[\r\n]+/g, ' ').trim().slice(0, 500)
}

export function validAddresses(to: string): boolean {
  const list = to.split(',').map((s) => s.trim()).filter(Boolean)
  return list.length > 0 && list.length <= 10 && list.every((a) => /^[^\s@<>]+@[^\s@<>]+\.[^\s@<>]+$/.test(a.replace(/^.*<(.+)>$/, '$1')))
}

// Subjects are stored RFC 2047 encoded; Gmail may hand them back either way.
const decodeWords = (s: string) =>
  s.replace(/=\?utf-8\?b\?([^?]*)\?=/gi, (_, b64: string) => Buffer.from(b64, 'base64').toString('utf8'))

// Why a draft may not be sent as described, or null if it is exactly that. The wearer approves
// the recipient and subject given to the send tool, so the draft must have the same ones.
export function draftMismatch(payload: GmailPart | undefined, to: string, subject: string): string | null {
  if (header(payload, 'Cc') || header(payload, 'Bcc')) return 'The draft has Cc or Bcc recipients.'
  if (header(payload, 'To').trim() !== cleanHeader(to)) return 'The recipient does not match the draft.'
  if (decodeWords(header(payload, 'Subject')).trim() !== cleanHeader(subject)) return 'The subject does not match the draft.'
  return null
}

// RFC 2822 message, base64url, for drafts.create. Subject is RFC 2047 encoded so any language works.
export function buildRaw(o: { to: string; subject: string; body: string; inReplyTo?: string; references?: string }): string {
  const subject = `=?UTF-8?B?${Buffer.from(cleanHeader(o.subject), 'utf8').toString('base64')}?=`
  const lines = [
    `To: ${cleanHeader(o.to)}`,
    `Subject: ${subject}`,
    'MIME-Version: 1.0',
    'Content-Type: text/plain; charset="UTF-8"',
    'Content-Transfer-Encoding: base64',
  ]
  if (o.inReplyTo) lines.push(`In-Reply-To: ${cleanHeader(o.inReplyTo)}`)
  if (o.references) lines.push(`References: ${cleanHeader(o.references)}`)
  const mime = `${lines.join('\r\n')}\r\n\r\n${Buffer.from(o.body, 'utf8').toString('base64')}`
  return Buffer.from(mime, 'utf8').toString('base64url')
}
