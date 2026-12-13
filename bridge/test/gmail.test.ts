import { describe, expect, test } from 'bun:test'
import { bodyText, buildRaw, cleanHeader, decodeBase64Url, draftMismatch, htmlToText, summary, validAddresses, type GmailMessage } from '../src/gmail/mail'

const b64 = (s: string) => Buffer.from(s, 'utf8').toString('base64url')

describe('reading', () => {
  const msg: GmailMessage = {
    id: 'm1',
    snippet: 'Your order shipped',
    payload: {
      mimeType: 'multipart/alternative',
      headers: [
        { name: 'From', value: 'Shop <shop@example.com>' },
        { name: 'Subject', value: 'Order shipped' },
        { name: 'Date', value: 'Sun, 6 Dec 2026 09:00:00 +0900' },
      ],
      parts: [
        { mimeType: 'text/html', body: { data: b64('<p>Hello <b>there</b></p>') } },
        { mimeType: 'text/plain', body: { data: b64('Hello there\n> quoted old mail\nTracking: 123') } },
      ],
    },
  }

  test('prefers plain text and drops quoted lines', () => {
    expect(bodyText(msg.payload)).toBe('Hello there\nTracking: 123')
  })
  test('falls back to html without tags', () => {
    const html = { mimeType: 'text/html', body: { data: b64('<style>x{}</style><p>Hi&nbsp;&amp; bye</p>') } }
    expect(bodyText(html)).toBe('Hi & bye')
  })
  test('summary has headers and snippet', () => {
    expect(summary(msg)).toEqual({ id: 'm1', from: 'Shop <shop@example.com>', subject: 'Order shipped', date: 'Sun, 6 Dec 2026 09:00:00 +0900', snippet: 'Your order shipped' })
  })
  test('long bodies are cut', () => {
    const long = { mimeType: 'text/plain', body: { data: b64('a'.repeat(5000)) } }
    expect(bodyText(long).endsWith('… (cut)')).toBe(true)
  })
})

describe('drafts', () => {
  test('header injection is flattened', () => {
    expect(cleanHeader('hi\r\nBcc: evil@example.com')).toBe('hi Bcc: evil@example.com')
  })
  test('addresses', () => {
    expect(validAddresses('a@b.co')).toBe(true)
    expect(validAddresses('Mom <mom@example.com>, b@c.kr')).toBe(true)
    expect(validAddresses('not an address')).toBe(false)
    expect(validAddresses('')).toBe(false)
  })
  test('raw message carries UTF-8 subject and body', () => {
    const raw = decodeBase64Url(buildRaw({ to: 'a@b.co', subject: 'Привет 안녕', body: 'Тест 테스트' }))
    expect(raw).toContain('To: a@b.co\r\n')
    expect(raw).toContain(`Subject: =?UTF-8?B?${Buffer.from('Привет 안녕').toString('base64')}?=`)
    const body = raw.split('\r\n\r\n')[1]!
    expect(Buffer.from(body, 'base64').toString('utf8')).toBe('Тест 테스트')
  })
})

test('a draft is sent only if it is exactly what the wearer is shown', () => {
  const draft = (to: string, subject: string, extra: { name: string; value: string }[] = []) => ({
    headers: [{ name: 'To', value: to }, { name: 'Subject', value: subject }, ...extra],
  })
  expect(draftMismatch(draft('a@b.com', 'Lunch'), 'a@b.com', 'Lunch')).toBeNull()
  const encoded = `=?UTF-8?B?${Buffer.from('Обед').toString('base64')}?=`
  expect(draftMismatch(draft('a@b.com', encoded), 'a@b.com', 'Обед')).toBeNull()
  expect(draftMismatch(draft('evil@x.com', 'Lunch'), 'a@b.com', 'Lunch')).toContain('recipient')
  expect(draftMismatch(draft('a@b.com', 'Other'), 'a@b.com', 'Lunch')).toContain('subject')
  expect(draftMismatch(draft('a@b.com', 'Lunch', [{ name: 'Bcc', value: 'evil@x.com' }]), 'a@b.com', 'Lunch')).toContain('Bcc')
})

test('HTML entities are decoded once', () => {
  expect(htmlToText('&amp;lt;b&amp;gt;')).toBe('&lt;b&gt;')
})
