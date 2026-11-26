<p align="center"><img src="Resources/AppIcon.png" width="160" alt="Cachalot icon"></p>

# Cachalot

**Talk to your [Orca](https://orca.dev) agents from the macOS menu bar.** Hold a key, say what you want, let go: your words land in the agent's chat as your own message, and the reply is read back to you. Turn on Conversation Mode and it keeps going hands-free.

Sperm whales (*cachalotes*) talk to each other in clicks that carry for kilometres. This one talks to your agents.

## Features

- **Push to talk**: hold **⌃⌥Space** (configurable), speak, release.
- **Conversation Mode**: after each reply Cachalot listens again; 1.5 s of silence sends, 8 s of nothing goes idle.
- **Interrupt by voice**: in Conversation Mode the mic runs through Apple's echo cancellation, so you can talk over the agent and it stops.
- **On-device speech recognition** with SpeechAnalyzer. Your audio never leaves the Mac. Agent names are fixed up automatically ("Gordi" → "Coordi").
- **Voices**: Apple on-device (picks the most natural installed voice), **ElevenLabs** (Flash v2.5, streaming), **OpenAI** (gpt-4o-mini-tts, streaming), or your own voice server. Replies are cleaned for speech (no code blocks, URLs or Markdown) and the first sentence starts playing while the rest is being synthesized.
- **Any bot** on any paired Orca server: pick it under *Talk to*.
- Menu bar only (no Dock icon), opens at login if you want.

## Requirements

- macOS 26 or later, Apple Silicon
- The [Orca](https://orca.dev) desktop app, with its `orca` CLI, signed in and paired with the server where your bots run
- Permissions: Microphone, Speech Recognition, Accessibility (to type into Orca's chat as you)

## Install

```sh
brew install --cask chdominguez/tap/cachalot
```

Cachalot isn't notarized yet. If macOS says it can't verify the app, run
`xattr -dr com.apple.quarantine /Applications/Cachalot.app` once (or allow it under System Settings → Privacy & Security).

### From source

Only the Xcode Command Line Tools are needed.

```sh
git clone https://github.com/chdominguez/cachalot && cd cachalot
./scripts/make-cert.sh   # once: a local signing identity so permissions survive rebuilds
./scripts/install.sh     # builds, installs to /Applications and launches
```

## How it works

```
 you ──⌃⌥Space──▶ mic ─▶ SpeechAnalyzer (on device) ─▶ text
                                                       │
            Orca desktop app ◀── Accessibility ────────┘   (opens the bot's chat, fills the
                   │                                         message box, presses Send)
                   ▼
            agent replies ──▶ orca agent read ──▶ TTS (Apple / ElevenLabs / OpenAI) ──▶ 🔊
```

- Orca has no API for posting *as the owner*, so Cachalot drives Orca's own UI through the Accessibility API, in the background when Orca allows it: no keyboard, mouse or clipboard involved. It then reads the chat back with `orca agent read` and only reports success when the message is really there.
- Playback and microphone share one `AVAudioEngine` with voice processing on, which is what makes barge-in possible without the mic hearing the agent.
- The turn-taking rules live in a pure state machine (`Sources/CachalotCore/Conversation.swift`) with unit tests.

### Voice server (optional)

If you already turn an agent's replies into audio on the server, Cachalot can play that instead (*Voice → Orca voice server*). The protocol is tiny:

- `GET /events`: Server-Sent Events. `data: <id>` per audio chunk, `event: end` when a reply is complete, `: ping` keep-alives.
- `GET /a/<id>`: the chunk as WAV (16-bit PCM).

## Development

```sh
swift test                 # unit tests (SSE parser, queue, endpointer, state machine, text cleanup…)
./scripts/build.sh         # build/Cachalot.app
swift scripts/make-icon.swift out.png   # the icon is drawn in code
```

Logs go to `~/Library/Logs/Cachalot.log`.

## Uninstall

```sh
brew uninstall --cask cachalot        # or: rm -rf /Applications/Cachalot.app
tccutil reset All com.chdominguez.Cachalot
defaults delete com.chdominguez.Cachalot
```

API keys are in the login Keychain under `com.chdominguez.Cachalot`.

## License

MIT
