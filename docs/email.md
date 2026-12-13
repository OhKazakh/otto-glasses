# Email (Gmail, optional)

Otto's brain gets four Gmail tools from `bridge/src/gmail/server.ts`, our own small MCP server:

| tool | what it does | allowed without asking |
|---|---|---|
| `gmail_search` | Gmail search ("is:unread newer_than:1d") → sender, subject, date, snippet | yes |
| `gmail_read` | one message as plain text, quoted parts dropped, max 4000 chars | yes |
| `gmail_draft` | creates a draft (new or reply in thread); nothing is sent | yes |
| `gmail_send_draft` | sends a draft, only if the recipient and subject it was given match the draft | **no**: Claude Code asks, the question goes to the phone, you answer by voice, nod or tap |

Scopes: `gmail.readonly` and `gmail.compose`. Otto can't delete mail, change labels or touch settings.
The token is in `~/.otto/gmail-token.json` (mode 600, outside the repo). Sign-in refuses any account other than `GMAIL_ACCOUNT` and revokes the token if you pick the wrong one.

## Setup (once, about 10 minutes)

1. Google Cloud Console, signed in with the Google account Otto should use: create a project ("Otto").
2. APIs & Services → Library → enable **Gmail API**.
3. OAuth consent screen: External, app name "Otto", that address as support and developer email. Add yourself as a **test user**. Leave it in Testing.
4. Credentials → Create credentials → OAuth client ID → **Desktop app**. Copy the client ID and secret.
5. Add to `bridge/.env`:
   ```
   GMAIL_CLIENT_ID=...
   GMAIL_CLIENT_SECRET=...
   GMAIL_ACCOUNT=you@gmail.com
   ```
6. Sign in. The script prints a link; open it in a browser where that account is signed in:
   ```
   cd bridge && bun run gmail-login
   ```
7. Turn the tools on for the brain: in `brain/.mcp.json` add
   ```json
   "gmail": { "command": "bun", "args": ["../bridge/src/gmail/server.ts"] }
   ```
   and add `"gmail"` to `enabledMcpjsonServers` in `brain/.claude/settings.json`. Then `scripts/stop-brain.sh && scripts/start-brain.sh`.

Sign out (deletes the token): `cd bridge && bun run gmail-login --sign-out`. To revoke on Google's side too: myaccount.google.com/permissions.

Testing-mode apps get refresh tokens that expire after 7 days, so expect to run `gmail-login` again weekly (same as re-signing the app). Publishing the consent screen removes that but needs Google's review for Gmail scopes; not worth it for one user.

## Try it

- "Any new email?" → search `is:unread newer_than:1d`, short summary of who and what.
- "What did Anna say?" → search, read, two-sentence summary.
- "Reply that I'll be there at 7" → draft, Otto reads it back, asks "Send it?"; "yes" → Claude Code approval on the phone → "yes" or a nod → sent.
