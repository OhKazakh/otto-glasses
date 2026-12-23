# Otto

A voice assistant for Ray-Ban Meta Gen 2 glasses that you build and run yourself. The iPhone app listens and speaks, and a Claude Code session on your own Mac does the thinking ([or another model you choose](#choose-the-brain)). There is no hosted service, and with Claude Code no API key.

This is a hobby project built on two previews (Meta's Device Access Toolkit and Claude Code channels), so expect rough edges. **It is for your own personal testing, not a released product:** some of Meta's toolkit features are experimental and may not be shipped in a production app without Meta's permission. It is an independent project, not affiliated with, endorsed or sponsored by Meta Platforms, EssilorLuxottica, Anthropic, OpenAI, Spotify or Google. Ray-Ban is a trademark of Luxottica; Meta, Claude, ChatGPT, Codex, Spotify and Gmail are trademarks of their owners and are used here only to say what Otto works with.

```
glasses ──Bluetooth── iPhone app ──Tailscale── gateway on your Mac ── Claude Code session
```

## Demo

![Otto in the iOS Simulator: a reminder that waits for a yes, a question about a saved note, and a question about a label](docs/media/otto-demo.gif)

Recorded in the iOS Simulator with mock glasses, **not on real glasses**. A script sends the questions as text and a stand-in gateway returns made-up, pre-written replies, so it shows the app's screens, not the quality or speed of real answers. The "photo" is a drawn test image. No sound; also as [MP4](docs/media/otto-demo.mp4).

| Ready | Read back, then your yes | A saved note | Look and ask |
|---|---|---|---|
| <img src="docs/media/otto-1-ready.png" alt="Home screen with Mac and mock glasses connected" width="200"> | <img src="docs/media/otto-2-confirm.png" alt="Reminder read back with Yes and No buttons" width="200"> | <img src="docs/media/otto-3-remember.png" alt="Answer to where the bike was left" width="200"> | <img src="docs/media/otto-4-label.png" alt="Answer about a drawn oat drink label, with the test image" width="200"> |

## What it does

- **Ask by voice.** Say "Hey Otto" (or your own phrase), double-press the capture button, or hold the button in the app. Replies are short and spoken. English, Russian, Korean, Spanish, French, German, Portuguese, Italian and Japanese are built in ([add your own](#add-a-language)).
- **Look and ask.** When a question is about something in front of you, it takes one photo: labels, prices, menus, signs, appliance buttons, a page, a screen.
- **Remember.** "Remember this" keeps a note and a photo for 24 hours, or until you delete it if you say "keep". "Where are my keys?" finds it.
- **On the phone:** reminders, calendar events, contacts, timers and maps. Anything that writes is read back first and waits for your yes (spoken, tapped, or a nod).
- **Calendar and weather** questions, answered from data the phone collects only when asked.
- **Lock screen and Dynamic Island** status.
- **Without the glasses** it works with the iPhone's camera and mic. **Without the Mac** a small on-device model answers simple text questions.
- **Optional:** Gmail (read, draft, send after your yes) and pausing Spotify while you talk.

## What you need

- Ray-Ban Meta Gen 2 glasses and the Meta AI app, with firmware and app versions that [the toolkit supports](https://wearables.developer.meta.com/docs/develop/dat/version-dependencies)
- An iPhone with iOS 26 or later (the offline fallback also needs Apple Intelligence)
- A Mac that stays on and awake, with macOS 26 or later and Xcode 26 or later
- An Apple ID (a free one works, see the limits below)
- [Claude Code](https://code.claude.com), logged in with your own claude.ai subscription, or [another account or API](#choose-the-brain). Otto's questions count against your usage.
- [Tailscale](https://tailscale.com) on the Mac and the iPhone, in the same tailnet, with MagicDNS on
- [Bun](https://bun.sh), and `brew install tmux xcodegen`

Tested on an iPhone 16 Pro with Ray-Ban Meta Gen 2, Xcode 27.2 and Bun 1.4.5.

## Setup

### 1. The Mac side

```bash
git clone https://github.com/OhKazakh/otto-glasses.git && cd otto-glasses
```

```bash
cd bridge && bun install && bun run init && cd ..
```

`init` creates `bridge/.env` with a random pairing token. Keep that file private.

```bash
scripts/start-brain.sh
```

```bash
tmux attach -t otto-brain
```

In that window, log in to Claude Code once and accept the prompts. The flag `--dangerously-load-development-channels` is needed because Otto's channel is a local one that isn't on Anthropic's approved list; it loads only `bridge/src/channel/shim.ts` from this folder. Anthropic describes this flag as being for testing channels you build. Use it only with your own account, for yourself, and don't share your gateway or token with anyone else. Detach with Ctrl-b then d.

Then start the gateway, either in a terminal:

```bash
cd bridge && bun run gateway
```

or as a login job, which also clears the brain's context at 4:00 every day:

```bash
scripts/install-launchd.sh
```

To remove those jobs, run `scripts/install-launchd.sh --uninstall`. To stop the brain, run `scripts/stop-brain.sh`.

Open http://127.0.0.1:8790 and send a test question from the page. Do this before touching the phone.

### 2. The voice

```bash
scripts/setup-voice.sh
```

This downloads the on-device text-to-speech model and libraries (checksums verified) into `ios/OttoVoice/`. It must run before the next step. It adds about 145 MB to the app.

### 3. The glasses

In the Meta AI app, pair the glasses, then open Settings → App Info and tap the version number five times. Turn on **Developer Mode**. You don't need a Developer Center project: the app ships with app ID `0`, which Developer Mode accepts.

### 4. The iPhone app

```bash
cp ios/Local.xcconfig.example ios/Local.xcconfig
```

Edit `ios/Local.xcconfig`:

| Setting | What to put |
|---|---|
| `DEVELOPMENT_TEAM` | your Apple Team ID |
| `OTTO_BUNDLE_ID` | a reverse-domain name of your own, such as `com.yourname.otto` |
| `META_APP_ID` | leave it out unless you made your own Meta project |

```bash
cd ios && xcodegen generate && open Otto.xcodeproj
```

In Xcode, choose your iPhone and press Run. The first time, turn on Developer Mode on the iPhone (Settings → Privacy & Security) and trust your certificate (Settings → General → VPN & Device Management).

### 5. Pair

In the app's settings:

1. Enter your Mac's Tailscale name, such as `my-mac.tail1234.ts.net`. Find it with `tailscale status --json` under `Self.DNSName`. A `100.x` address won't work, because iOS blocks plain WebSockets to a bare IP.
2. Enter `OTTO_TOKEN` from `bridge/.env`. The app stores it in the Keychain.
3. Tap **Connect glasses**, approve in Meta AI, then allow the camera.
4. Turn on the wake word if you want it.
5. Optional: paste a short profile under **About me** ([how](docs/about-me-prompt.md)).

### Optional extras

- **Gmail:** [docs/email.md](docs/email.md). Off by default.
- **Spotify:** needs Premium and your own app at developer.spotify.com with the redirect URI `ottomusic://spotify`. Paste its client ID in the app. Read [Spotify's Developer Policy](https://developer.spotify.com/policy) first: it restricts letting people control Spotify by voice, and following it is your responsibility.

## Choose the brain

Claude Code is the default and the only one with every feature. To use another account or API, run this and follow the questions:

```bash
cd bridge && bun run brain
```

| You have | Choose | Sign-in | Tried for real? |
|---|---|---|---|
| A Claude account | `claude` | Claude Code login | yes |
| A ChatGPT plan | `codex` | Codex CLI login | no |
| An API key: OpenAI, Anthropic, Google Gemini, OpenRouter, xAI, Mistral, Groq, DeepSeek | its name | paste the key | no |
| A model on your Mac: Ollama, LM Studio | `ollama`, `lmstudio` | none | no |
| Any other OpenAI-compatible API | `custom` | its address and key | no |

**Everything except Claude Code has only been tested against stand-ins**, not the real services. Expect to fix something on the first run, and check how fast and how good the answers are before you rely on it.

The chooser lists the models your key can use. Pick one that reads images, or photo questions fail. Keys are saved in `bridge/.env` on your Mac, each under its own name, and are only sent to that provider. API keys are billed by the provider for every question, and each one sends the instructions, your memory files and the last ten exchanges.

Then restart the brain with `scripts/stop-brain.sh` and `scripts/start-brain.sh`. For anything but Claude Code the tmux window shows a log, and there are no prompts to accept.

For **Codex**, install the CLI (`curl -fsSL https://chatgpt.com/codex/install.sh | sh`) and sign in once with your ChatGPT account. Otto uses a Codex home of its own, so your settings, `AGENTS.md`, MCP servers and history stay out of it:

```bash
mkdir -p ~/.otto/codex-home && CODEX_HOME=~/.otto/codex-home codex login
```

**Not offered:** signing in with a Google account. Gemini CLI no longer serves personal accounts, and its replacement, Antigravity CLI, has permission settings that apply to your whole account and takes no photos when scripted. Use a Gemini API key instead. Other chat subscriptions aren't connected, and they usually don't include API access. Anthropic describes its OpenAI-compatible address as meant for testing, so for long-term Claude use stay with Claude Code.

### What differs

| | Claude Code | Codex | API or local model |
|---|---|---|---|
| Conversation | one long session | one thread, resumed for each question | the last ten exchanges, newest photo only |
| Web search | live | OpenAI's cached index, so prices and news can be old | none |
| Memory | reads and writes the files | gets the files, asks for line changes | same as Codex |
| Old saved photos | can look at them again | only the note | only the note |
| Gmail | optional | **not available** | **not available** |
| Voice approvals | asked, you answer by voice | only before saving to memory | same as Codex |
| Clearing (idle hour, 4:00) | `/clear` | new thread; everything in `~/.otto/codex-home` but the sign-in is deleted | history dropped |

Gmail is left off on purpose: the only thing the bridge asks you about with these brains is saving to memory, not sending. Reminders, calendar events and contacts work as before, because the phone itself reads them back and waits for your yes.

An API or local model gets no tools at all. Codex runs in its read-only sandbox with the shell, image viewer, apps, plugins, hooks and sub-agents turned off. The bridge never passes a flag that loosens approvals or the sandbox, and `codex exec` turns down any approval request. The shell is off because that sandbox can still read files anywhere on your Mac.

`brain/CLAUDE.md` is still where you change how it talks. The bridge adds a few lines saying what the brain can't do.

To add an API, add a line to [apis.ts](bridge/src/brain/apis.ts). For another kind of model, implement [Provider](bridge/src/brain/provider.ts) as [codex.ts](bridge/src/brain/codex.ts) and [api.ts](bridge/src/brain/api.ts) do, and add it to [brains.ts](bridge/src/brain/brains.ts).

## Settings on the Mac

| Variable | Default | Meaning |
|---|---|---|
| `OTTO_BRAIN` | `claude` | which brain; set it with `bun run brain` (`bridge/.env`, or when running `start-brain.sh`) |
| `OTTO_KEY_<NAME>`, `OTTO_MODEL_<NAME>`, `OTTO_URL_<NAME>` | none | each brain's key, model and address (`bridge/.env`, written by `bun run brain`) |
| `OTTO_MODEL` | `sonnet`; others: their saved model | model, set when running `start-brain.sh` |
| `OTTO_EFFORT` | `low` | Claude Code's effort level, same place |
| `OTTO_BRAIN_TIMEOUT_S` | `90` | other brains: give up on a question after this long (`bridge/.env`) |
| `OTTO_PORT` | `8790` | gateway port (`bridge/.env`) |
| `OTTO_BIND_TAILSCALE` | `1` | `0` keeps the gateway on localhost only (`bridge/.env`) |
| `OTTO_IDLE_CLEAR_MIN` | `60` | clear the brain's context after this many idle minutes, `0` for never |

How the brain talks and behaves is plain text in [brain/CLAUDE.md](brain/CLAUDE.md). Edit it to taste.

## Add a language

Pick the language in the app's settings. The first time, iOS may need its on-device speech model: add that language's keyboard under Settings → General → Keyboard and turn on Dictation.

The phrases for the newer languages haven't been tested by voice. Corrections are welcome.

Everything per-language is in [Languages.swift](ios/OttoCore/Sources/OttoCore/Languages.swift): the wake phrase, the words that trigger a photo or the calendar, yes and no, and what Otto says. Add a case and its phrases there, then add the code to `bridge/src/shared/protocol.ts` and `bridge/src/gateway/page.html`. The natural voice covers [31 languages](https://huggingface.co/Supertone/supertonic-3); others fall back to Apple's voice.

## Make it yours

Fork it and change what you like, under the MIT licence. The name, the wake phrase (also in the app) and how the assistant talks ([brain/CLAUDE.md](brain/CLAUDE.md)) are the usual first edits.

## Safety

Otto is an experiment, not a safety or medical tool. Answers come from an AI reading a photo or a misheard question and can be wrong.

- Don't rely on it for allergens, medicine, food safety, dosages, legal or money decisions. Read the label yourself or ask a professional.
- Don't use it while driving, cycling or doing anything that needs your full attention.
- You are responsible for what it sends, adds or deletes on your behalf (email, calendar, reminders, contacts). Check the read-back before you say yes.
- Wearing a camera and an always-listening microphone around other people is regulated differently in different places. Ask before photographing people, and switch it off where recording isn't allowed.
- Don't record anyone secretly, cover or disable the capture light, or use this to identify people by face or voice. Meta's [Acceptable Use Policy](https://wearables.developer.meta.com/acceptable-use-policy) forbids it.

## Privacy

The full policy is in [PRIVACY.md](PRIVACY.md).

- Your questions, photos, calendar entries for schedule questions and saved notes are processed by Claude on your account. With another brain they go to that provider instead, under its data terms (with OpenRouter, also to whoever runs the model; with Ollama or LM Studio on your Mac, nowhere), and it gets all your memory files, not only the one a question needs.
- Speech is turned into text on the iPhone. Audio is not sent to your Mac.
- Weather uses [Open-Meteo](https://open-meteo.com) with a rough location (about 10 km). Weather data by Open-Meteo.com, licensed [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). The free API is for non-commercial use only.
- Notes live in `brain/memory/` on your Mac, which git ignores. Photos are deleted after the reply unless you asked to remember them.
- The gateway listens only on localhost and your Tailscale address, and requires the pairing token.
- The brain is told never to identify people from their face. Follow the laws where you are about cameras and recording.

## Known limits

- **7 days.** With a free Apple ID the app stops opening after 7 days. Connect the phone and press Run again. A free account also has no push, so the Live Activity goes stale when the app isn't running.
- **Photos are slow.** A glasses photo crosses Bluetooth in about 7 to 12 seconds. Text answers take 2 to 4 seconds. Faster stream frames need the Hotspot entitlement, which requires the paid Apple Developer Program.
- **The wake word** needs the mic open, which costs battery. With the glasses mic, music sounds like a phone call; use **Use iPhone mic** to keep it normal.
- **Music and wake word** don't fully cooperate: Otto talks over music rather than lowering it.
- **The capture button** reaches Otto only while a camera session is open (about a minute after a photo), and only as a double press.
- **The Mac must be awake** and the brain session running. After a restart, run `scripts/start-brain.sh` again and answer any prompt.
- **Gmail** sign-in expires every 7 days while your Google app is in testing mode.
- Meta's toolkit and Claude Code channels are previews and can change or break.

## Development

```
bridge/   gateway (Bun), the channel shim that Claude Code starts, and src/brain/ for other brains
brain/    the brain session's instructions, settings and memory
ios/      iPhone app (XcodeGen), OttoCore and OttoVoice packages
scripts/  start and stop the brain, voice download, launchd jobs
```

```bash
cd bridge && bun test && bun run typecheck
```

```bash
cd ios/OttoCore && swift test
```

```bash
cd ios && xcodegen generate && xcodebuild -project Otto.xcodeproj -scheme Otto -destination 'generic/platform=iOS Simulator' -derivedDataPath build/dd build
```

Run `xcodegen generate` after editing `ios/project.yml` or adding files. The wire protocol is in [docs/protocol.md](docs/protocol.md).

## Third-party parts

Nothing third-party is stored in this repository. The build downloads these, each under its own terms:

| Part | Used for | Licence |
|---|---|---|
| [Meta Wearables Device Access Toolkit](https://github.com/meta/meta-wearables-dat-ios) | glasses camera, buttons, motion | Meta's Wearables Developer Terms |
| [Supertonic 3](https://huggingface.co/Supertone/supertonic-3) model | the voice | code MIT, model OpenRAIL-M, which has use restrictions ([licence](https://huggingface.co/Supertone/supertonic-3)) |
| [sherpa-onnx](https://github.com/k2-fsa/sherpa-onnx) | runs the voice | Apache-2.0; its prebuilt library includes espeak-ng (GPL-3.0) |
| [ONNX Runtime](https://github.com/microsoft/onnxruntime) | runs the model | MIT |
| MCP TypeScript SDK, zod | bridge | MIT |
| [Open-Meteo](https://open-meteo.com) API | weather | data CC BY 4.0, free tier non-commercial |

Each person who builds Otto uses the Meta toolkit under their own acceptance of Meta's [Wearables Developer Terms](https://wearables.developer.meta.com/terms) and [Acceptable Use Policy](https://wearables.developer.meta.com/acceptable-use-policy). The toolkit is not part of this repository.

Building the app for your own phone is fine. If you want to **distribute** a built app, check the GPL and OpenRAIL-M terms first.

The channel was written after reading Anthropic's fakechat example (Apache-2.0); no code is copied from it.

## Licence

[MIT](LICENSE)
