# Otto protocol v1

Source of truth: `bridge/src/shared/protocol.ts` (zod schemas). Tests: `bridge/test/protocol.test.ts`.

```
phone ──ws://<mac-name>.<tailnet>.ts.net:8790/ws──▶ gateway ──ws://127.0.0.1:8790/shim──▶ channel shim ──stdio MCP──▶ Claude Code (brain)
```

JSON text frames. Every message has `type`. Max frame 4 MB.

## Connection rules
- The phone sends `hello` first, within 5 s. Wrong token or anything else first: error `unauthorized`, close code 4001.
- Loopback listener (`127.0.0.1`): `Host` must be `localhost`/`127.0.0.1` with our port; an `Origin`, if present, must be our own page. `/shim` refuses any `Origin`.
- Tailnet listener (the Mac's `100.x` address): `/ws` only, and any `Origin` header is refused (native apps don't send one; browsers always do).
- Close codes: 4000 replaced (shim only), 4001 unauthorized, 4002 bad first message.

## Phone → gateway

| type | fields |
|---|---|
| `hello` | `token`, `device`, `appVersion?`, `protocol?` (default 1) |
| `ask` | `id` (`[A-Za-z0-9_-]{1,64}`, unique), `text` (1–4000), `lang` (`en`\|`ru`\|`ko`\|`es`\|`fr`\|`de`\|`pt`\|`it`\|`ja`), `image?`, `context`, `timings?`, `queue_if_offline?` (default false) |
| `verdict` | `request_id` (5 letters a–z without l), `behavior` (`allow`\|`deny`), `via` (`voice`\|`nod`\|`tap`) |
| `action_result` | `id`, `action_index`, `ok`, `detail?` |
| `ping` | |

`image`: `{ mime: "image/jpeg", data: <base64>, w, h }`, decoded size ≤ 2 MB, must start with the JPEG magic bytes. The phone sends ≤720p.

`context`: `{ time (ISO 8601 with offset), timezone (IANA), location?, mode (default "normal"), battery? (0–100), source: "glasses"|"phone"|"web" }`.

`timings`: phone-side milliseconds by stage, e.g. `{ "wake": 180, "stt": 420, "capture": 1300 }`. Logged, never sent to the brain.

## Gateway → phone

| type | fields | when |
|---|---|---|
| `hello_ok` | `protocol`, `brain` (`up`\|`down`) | after a good `hello` |
| `brain` | `state` | brain connects or drops |
| `ack` | `id`, `received_at`, `queued` | every accepted `ask` |
| `reply` | `id`, `speak`, `lang`, `card?`, `actions?` | the brain answered |
| `approval` | `request_id`, `tool_name`, `description`, `input_preview` | Claude Code needs a yes/no |
| `approval_closed` | `request_id` | answered elsewhere, expired, or brain gone |
| `error` | `id?`, `code`, `message` | see below |
| `pong` | | reply to `ping` |

Error codes: `bad_message`, `unauthorized`, `brain_offline`, `duplicate_id`, `bad_image`, `unknown_request`, `queue_full`, `expired`.

`actions[]`: `{ type, params, confirm }`. Params per type:

| type | params | runs |
|---|---|---|
| `reminder.add` | `title`, `due?` | after a yes |
| `calendar.add` | `title`, `start`, `end?` (default +1 h), `location?`, `url?` (http/https only) | after a yes |
| `contact.add` | `name`, `phone?`, `email?`, `company?` | after a yes |
| `timer.start` | `seconds` (1 to 86400), `label?` | at once |
| `map.open` | `query` | at once |
| `photo.request` | `reason?` | at once: the next question takes a photo |

Dates are ISO 8601; without an offset they're read in the phone's time zone. The phone reads back every reminder, calendar event and contact with the actual values, and waits for a voice or tapped yes, whatever `confirm` says. Proposals nobody answers expire after 2 minutes or when the next question goes out. A malformed action is skipped and reported; the rest of the reply still runs. The phone reports each outcome with `action_result`.

## Brain offline
- Default: `error brain_offline` right away, so the phone can use its on-device fallback.
- With `queue_if_offline: true`: queued (max 20, 15 min), delivered in order when the brain connects; `error expired` if it never does.
- If the brain drops after receiving a question: `error brain_offline` for that id.
- A reply produced while no phone is connected is held for 10 minutes and delivered on the next `hello`.

## What the brain sees
An `ask` becomes one channel event:

```
<channel source="otto" id="a1" lang="en" device="glasses" file_path="/Users/…/.otto/inbox/a1.jpg">
what is this?
[time=2026-12-05T14:03:00+09:00 Asia/Tokyo · battery=82%]
</channel>
```

The brain answers with the MCP tool `reply({id, speak, lang, card?, actions?})`, once per id. A second reply for the same id returns an error to the brain.

With `OTTO_BRAIN` set to another model, `bridge/src/brain/` takes the shim's place on `/shim` with the same messages: it turns each event into one run of that model and sends the `reply` itself. It sends no `approval`.

## Photos
Written to `~/.otto/inbox/<id>.jpg` (mode 600), deleted when the reply is delivered, when the ask fails, after 10 minutes, and when the gateway starts. Nothing in the inbox is synced or committed.

## Permission relay
Claude Code → shim `notifications/claude/channel/permission_request` → gateway `approval` → phone speaks it → phone `verdict` → shim `notifications/claude/channel/permission`. The gateway forwards a verdict only for an open `request_id`, at most once. The terminal prompt stays live; whichever answer comes first wins.

## Latency log
`~/.otto/logs/latency.jsonl`, one line per delivered reply: `id`, `source`, `has_image`, phone `timings`, `received_at`, `to_brain_ms` (queue wait), `brain_ms` (event to reply), `delivered`. No question or answer text.
