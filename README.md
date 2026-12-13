<p align="center">
  <img src="./assets/logo.png" alt="Zerm logo" width="120" height="120" />
</p>

<h1 align="center">Zerm</h1>

<p align="center">
  Native macOS voice dictation, file transcription with speaker identification, read aloud, and auto-paste.
</p>

<p align="center">
  <a href="https://github.com/arcusis/Zerm/actions/workflows/ci.yml"><img alt="CI" src="https://img.shields.io/github/actions/workflow/status/arcusis/Zerm/ci.yml?branch=Production&label=ci"></a>
  <a href="https://github.com/arcusis/Zerm/releases"><img alt="Latest release" src="https://img.shields.io/github/v/release/arcusis/Zerm?include_prereleases&label=release"></a>
  <a href="./LICENSE"><img alt="License" src="https://img.shields.io/badge/license-GPLv3-blue"></a>
  <a href="https://zerem.arcusis.com/"><img alt="Website" src="https://img.shields.io/badge/website-zerem.arcusis.com-111111"></a>
</p>

Zerm is a native macOS application for turning speech into clean text quickly.
It records from your microphone, transcribes with local and cloud engines,
applies optional enhancement prompts, adapts to the active app or website
through Power Mode, and pastes the result directly at your cursor. It also
transcribes audio and video files with each speaker identified, and reads
selected text aloud.

## Attribution

Zerm is based on the open-source project
[VoiceInk](https://github.com/Beingpax/VoiceInk) by
[Beingpax](https://github.com/Beingpax). VoiceInk provided the foundation for
the native macOS app architecture, dictation workflow, transcription pipeline,
Power Mode concept, model management, and many supporting services.

This repository is not trying to hide that lineage. Zerm is a modified GPLv3
derivative adapted for Arcusis branding, product direction, and ongoing
development. We keep the GPLv3 license, preserve attribution, and link back to
the upstream project so users and contributors can inspect the original work.

Additional attribution details are kept in [NOTICE](./NOTICE).

## Contents

- [Attribution](#attribution)
- [Features](#features)
- [Install](#install)
- [Requirements](#requirements)
- [Build From Source](#build-from-source)
- [Project Structure](#project-structure)
- [Privacy](#privacy)
- [Contributing](#contributing)
- [License](#license)

## Features

Zerm is built around **three on-device AI models** the app downloads and manages for you — speech-to-text, text-to-speech, and a small agentic LLM — so the core experience is fast, private, and works offline. Cloud providers remain available for every task as an option.

| Model | Job | Engine |
| --- | --- | --- |
| 🎙️ Parakeet / Whisper | Speech-to-Text (dictation, file transcription) | FluidAudio / `whisper.cpp` |
| 🔊 Kokoro | Text-to-Speech (Read Aloud) | `sherpa-onnx` |
| 🧠 Gemma | Agentic layer (smart reading + enhancement) | `llama.cpp` |

- **Fast dictation workflow** — global shortcut, push-to-talk recording, auto-stop, and auto-paste at the cursor.
- **Read Aloud** — select text anywhere, press a shortcut, and Zerm reads it in a natural voice (local Kokoro or cloud).
- **Smart Reading** — text is cleaned (acronyms, URLs, code, emoji, tables) and optionally rewritten by the on-device LLM so it sounds human, not robotic.
- **AI enhancement** — one Output setting (Instant, Instant + Refine, or Enhanced) decides whether text is cleaned up by the local model (no API key) or a cloud provider; skipped or failed enhancements are reported, never silent.
- **Transcribe File** — drop in audio or video for a full transcript with speaker identification, renameable speakers, and TXT, Markdown, SRT, WebVTT, or JSON export.
- **Power Mode** — per-app and per-website model, language, output, prompt, and text settings that inherit your global settings unless you override them.
- **Local + cloud everywhere** — Parakeet, Whisper (including ivrit.ai Hebrew models), and Apple Speech locally, with hardware-based recommendations; eleven cloud speech providers; Kokoro for TTS; Gemma/Ollama for the LLM — plus cloud providers you explicitly configure.
- **Personal dictionary**, **history**, and a **dashboard** that follows the range you pick.
- **English and Hebrew** throughout the interface.
- **Explicit macOS permissions flow** for microphone, Accessibility, and screen context.

User documentation lives on the [website](https://zerem.arcusis.com/docs/).

See the [project wiki](https://github.com/arcusis/Zerm/wiki) for architecture and subsystem docs.

## Install

Download the latest macOS build from the
[Releases](https://github.com/arcusis/Zerm/releases) page or the
[project website](https://zerem.arcusis.com/).

Zerm is currently focused on macOS.

## Requirements

- macOS 14.4 or later
- Microphone permission
- Accessibility permission for auto-paste and global insertion workflows
- Screen Recording permission only when screen/context-aware features are enabled

## Build From Source

The Xcode project lives at the repository root (`Zerm.xcodeproj`).

Prerequisites:

- Xcode 16 or newer
- macOS 14.4 or newer
- Swift Package Manager dependencies resolved by Xcode

Build from the command line:

```sh
xcodebuild \
  -project Zerm.xcodeproj \
  -scheme Zerm \
  -configuration Debug \
  CODE_SIGNING_ALLOWED=NO \
  build
```

Or use the Makefile to build, sign ad-hoc, and install to `/Applications`:

```sh
make install
```

For detailed local build notes, see [BUILDING.md](./BUILDING.md).

## Project Structure

| Path | Purpose |
| --- | --- |
| `Zerm.xcodeproj` | Xcode project (app target, tests) |
| `Zerm/` | Native Swift/SwiftUI macOS app source |
| `Zerm/Transcription/` | Speech-to-text engines, providers, and processing pipeline |
| `Zerm/TextToSpeech/` | Read Aloud (text-to-speech) — providers, player, Kokoro |
| `Zerm/LocalLLM/` | On-device LLM (llama.cpp / Gemma) for smart reading & enhancement |
| `Zerm/PowerMode/` | App, URL, and context-aware prompt selection |
| `Zerm/Views/` | SwiftUI application interface |
| `Zerm/Services/` | App services, settings, dictionaries, model management, and integrations |
| `Makefile` | Local build + ad-hoc install helpers |
| `docs/` | Cloudflare Workers website (generated docs pages included) |
| `site-content/docs/` | Markdown sources for the website documentation (`make site` regenerates) |
| `NOTICE` | Upstream attribution and derivative-work notes |
| `LICENSE` | GPLv3 license text |

## Privacy

Zerm is designed to make privacy boundaries explicit.

- Local transcription paths keep audio on the device.
- Cloud transcription and AI providers require user configuration before use.
- History and stored request payloads should be treated carefully because they may contain dictated text.
- Power Mode and screen-context features may require macOS permissions so Zerm can understand where the text is being inserted.

See [Notebook/Zerm Runtime Privacy Model.md](./Notebook/Zerm%20Runtime%20Privacy%20Model.md)
for project notes on runtime privacy behavior.

## Contributing

Issues and pull requests are welcome when they are aligned with the macOS app.

Before opening a PR:

1. Keep changes focused and describe the user-facing behavior.
2. Preserve GPLv3 attribution for VoiceInk-derived code.
3. Add or update tests for high-risk behavior.
4. Include screenshots or short recordings for UI changes.
5. Note any macOS permissions or signing behavior that could affect testing.

## License

Zerm is licensed under the
[GNU General Public License v3.0](./LICENSE).

Because Zerm is derived from [VoiceInk](https://github.com/Beingpax/VoiceInk),
the GPLv3 license and upstream attribution are part of the public project
identity. See [NOTICE](./NOTICE) for source attribution and modification notes.

Built by [Arcusis](https://arcusis.com), based on VoiceInk by Beingpax.

### Publish the website

Cloudflare Workers serves [zerem.arcusis.com](https://zerem.arcusis.com/) from `docs/`.
After regenerating pages, run `node --test scripts/build-site.test.mjs` and
`wrangler deploy --dry-run`. From an authenticated Arcusis deployment environment,
run `wrangler deploy` and verify the homepage, `/appcast.xml` and `/announcements.json`.
Publish the Worker whenever release feeds change. Older installations use the
compatibility feeds published by the Legacy links and updater feeds workflow.
