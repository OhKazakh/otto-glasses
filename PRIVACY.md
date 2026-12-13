# Privacy policy

Otto is source code that you build and run yourself. The Otto authors run no server and collect nothing: no accounts, analytics or crash reports. Whoever builds and runs a copy (you) controls the data in it. If you let anyone else use your build, you are responsible for telling them what follows.

## What is processed, why and where

| Data | Why | Where it goes |
|---|---|---|
| Your speech | to hear the wake word and your question | turned into text on the iPhone; the audio is not sent to your Mac |
| Your question, as text | to answer it | your Mac, then the AI provider of the [brain you choose](README.md#choose-the-brain): Anthropic by default. With a model on your Mac (Ollama, LM Studio) it goes no further |
| Photos | only when a question needs one, or you take one | the same route. The Mac's temporary copy is deleted after the reply, unless you asked Otto to remember it |
| Calendar entries | only for questions about your schedule | the same route |
| Notes, facts, people you name, your "About me" profile | only when you say "save", "remember" or "keep", or save the profile | `brain/memory/` on your Mac, and your AI provider when a question uses them. Brains other than Claude Code send all of these files, not only what a question needs |
| Rough location (about 10 km) | weather questions | [Open-Meteo](https://open-meteo.com) |
| Contacts, reminders, timers | to do what you ask | handled on the iPhone; what you say about them is part of your question |
| Email (optional, off by default) | to read, draft and send when you ask | Google, and your AI provider for what it reads |
| Spotify sign-in (optional) | to pause and resume your music | Spotify; the sign-in token is kept in the iPhone's Keychain |
| Response timings | to measure speed | a log on your Mac |

The pairing token is kept in the iPhone's Keychain and in `bridge/.env` on your Mac. Any API key you add is kept in `bridge/.env` too, and sent only to that provider. Traffic between the two goes over your own Tailscale network.

Your AI provider (with OpenRouter, also whoever runs the model), Google, Spotify, Open-Meteo, Tailscale, Apple and Meta handle data under their own policies.

## How long it is kept

- "Remember this" notes and photos: 24 hours, unless you say "keep".
- Other saved notes and facts: until you delete them.
- Your AI tool may keep its own session history on the Mac (Claude Code: under `~/.otto/claude-config/projects/`; Codex: under `~/.otto/codex-home/`), and your provider keeps data as your account settings say. API and local-model brains keep only the recent turns, in memory, until the brain is cleared or stopped.

## Deleting it

- In the app, open **Storage** to delete everything Otto saved on the Mac.
- To remove session history too, delete the folders above that belong to Otto.
- Delete data held by your AI provider, Google or Spotify through those accounts.
- Delete the app to remove what it keeps on the iPhone, and revoke its access in Google and Spotify if you connected them.

## Other people

Otto can hear and photograph people near you. Ask before photographing someone, don't record anyone secretly, don't cover or disable the glasses' capture light, and don't use it to identify people. Say "camera off" to stop all capture.

## Questions

Open an issue on this repository. Don't put personal data in it.
