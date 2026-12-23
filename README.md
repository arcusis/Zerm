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
  <a href="https://zerm.arcusis.com/"><img alt="Website" src="https://img.shields.io/badge/website-zerm.arcusis.com-111111"></a>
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

Zerm is a modified GPLv3 derivative of VoiceInk. See [NOTICE](./NOTICE)
for upstream credits and third-party licenses.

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

Choose a model for each task. After downloading the required models, you can dictate, transcribe files, and read text aloud on your Mac. You can also configure cloud providers separately for each task.

| Task | Local model examples | Runtime |
| --- | --- | --- |
| Dictation and file transcription | Parakeet, Whisper | FluidAudio, `whisper.cpp` |
| Read Aloud | Kokoro | `sherpa-onnx` |
| Text refinement and Smart Reading | Gemma, Qwen | `llama.cpp` |

- **Dictation** — hold a shortcut to record, or use automatic stop. Paste the transcript at the cursor.
- **Output timing** — Instant pastes the transcript immediately. Instant + Refine edits it in place when the destination supports it. Enhanced waits for the result before pasting.
- **Read Aloud** — select text and press a shortcut to listen. Smart Reading can simplify URLs, tables, and code for speech.
- **File transcription** — label and rename speakers, then export TXT, Markdown, SRT, WebVTT, or JSON.
- **Power Modes** — override the model, language, output timing, or prompt for specific apps and websites.
- **Clipboard History** — search saved items, filter by source app, and copy or paste an earlier item.
- **Vocabulary** — save preferred spellings and define explicit word replacements.
- **Interface languages** — English and Hebrew.

User documentation lives on the [website](https://zerm.arcusis.com/docs/).

See the [project wiki](https://github.com/arcusis/Zerm/wiki) for architecture and subsystem docs.

### Dictation for coding agents

In Enhancement, choose **Instant** and enable **Refine after pasting** to paste immediately and let AI edit in place. If Zerm cannot safely edit the original field, check History for the refinement. Choose **Enhanced** to wait for one final paste.

In Power Modes, use the pencil to edit a mode and turn on **Token efficiency**. Local rules trim spoken introductions before paste. With AI enabled, Zerm also asks for a shorter instruction and rejects rewrites that fail its preservation checks. Review commands before sending. Use Vocabulary for preferred spellings and word replacements for explicit aliases.

### Local Power Mode access

Enable **Power Modes → … → Local agent access** only if you trust other processes in your login session. While enabled, they can read mode summaries, app identifiers, website rules, installed enhancement models and global output timing. Each write requires approval in Zerm. The interface excludes transcripts, prompts and credentials.

With Zerm running, use the Swift command line tool from this checkout.

```sh
scripts/zermctl.swift
scripts/zermctl.swift '{"action":"create","name":"Code agent","apps":["com.example.Editor"],"output":"instantRefine","tokenEfficiency":true}'
```

Replace the example bundle identifier with your editor’s. To change a mode, send `"action":"update"`, the `id` from the list, and only the fields to change. Supported fields are `name`, `enabled`, `apps` (replaces the entire app list), `output` (`instant`, `instantRefine`, or `enhanced`), `tokenEfficiency`, and `localModel` (an installed model display name).

For individual assignments use `addApps`, `removeApps`, `addWebsites`, and `removeWebsites` with arrays of bundle identifiers or website rules. Use the mode UUID returned by the list. For example, this request adds one editor and one site while retaining the other assignments.

```json
{"action":"update","id":"<mode UUID>","addApps":["com.example.Editor"],"addWebsites":["github.com/arcusis"]}
```

Use a hostname with an optional port and path. Website rules include subdomains and child paths. URLs with credentials, query strings or fragments are excluded from the bridge. Missing removals, duplicate assignments and conflicting edits reject the entire change. Review the previous and proposed settings in Zerm before applying.

## Install

Download the latest macOS build from the
[Releases](https://github.com/arcusis/Zerm/releases) page or the
[project website](https://zerm.arcusis.com/).

## Requirements

- Apple silicon Mac running macOS 14.4 or later
- Microphone permission
- Accessibility permission for auto-paste and global insertion workflows
- Screen Recording permission only when screen/context-aware features are enabled

## Build From Source

On an Apple silicon Mac with Xcode and Git installed, build a development copy from the repository root.

```sh
make dev-app
```

The Makefile prepares the native dependencies and creates `.dev-build/Zerm Dev.app` with a separate bundle identifier. Run `make test` for the unit suite. Use `make install` only when you intend to replace `/Applications/Zerm.app`.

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

Please [report bugs and suggest improvements](https://github.com/arcusis/Zerm/issues/new/choose). Maintainers use pull requests for review. See [Contributing](CONTRIBUTING.md) for project policy and local verification.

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

Cloudflare Workers serves [zerm.arcusis.com](https://zerm.arcusis.com/) from `docs/`.
After regenerating pages, run `make test-tools` and
`wrangler deploy --dry-run`. From an authenticated Arcusis deployment environment,
run `wrangler deploy` and verify the homepage, `/appcast.xml` and `/announcements.json`.
Zerm 2.9.0 reads its feeds from zerem.arcusis.com, so the Worker keeps that domain
attached: it serves `/appcast.xml` and `/announcements.json` there directly and
redirects every other path to zerm.arcusis.com (`worker/index.mjs`).
Publish the Worker whenever release feeds change. Older installations use the
compatibility feeds published by the Legacy links and updater feeds workflow.
