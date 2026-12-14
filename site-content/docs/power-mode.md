---
title: Power Mode
eyebrow: Context
summary: Change dictation settings automatically for the app you are in — or the website you are on — without touching your global settings.
---

Use a different prompt in Mail and your code editor, or choose a language for one website. Zerem selects the matching mode when you start recording.

## Edit and reorder modes

Click the pencil next to a mode to edit it. Drag the handle to change its position. When two modes match the same website or app, put the more specific rule first.

## Dictate a coding prompt

Open your coding mode and turn on **Token efficiency**. Zerem trims spoken introductions before inserting the prompt, including in Instant mode. With enhancement enabled, it also asks the model to shorten the instruction. Review commands, paths, and constraints before sending. Leave Auto Send off if you want to review every prompt.

## Local agent access

Open the **Power Modes** menu and enable **Local agent access** only if you trust other processes running under your account. While enabled, they can read mode summaries, app and website assignments, installed enhancement models, and output settings. The interface excludes transcripts, prompt text, and credentials.

Ask a local agent to add a website to a mode or change its output timing. Check the proposed changes in Zerem and approve or decline them. Each edit needs approval. Turn access off in the same menu when finished.

## Global settings stay in charge

Every setting in a Power Mode starts as **Use global setting**. A mode changes only what
you explicitly choose, and everything else follows your global settings — including when
you change them later.

A choice you make in a mode applies only to dictations in that mode's apps and websites.
It never changes your global settings, and nothing carries over after the recording. The
settings are decided once, when a recording starts, and stay fixed for that recording.

## What triggers a mode

Every mode can list applications, websites, or both. When you start a recording, Zerem
resolves which mode applies in a fixed order:

1. **Shortcut.** If you started the recording with a mode's own shortcut, that mode
   applies.
2. **Website.** If the frontmost app is a supported browser, Zerem reads the URL of the
   active tab and looks for a mode whose website list matches it.
3. **Application.** Otherwise — or if no website matched — Zerem looks for a mode whose
   application list contains the frontmost app.
4. **Default.** If neither matched, the mode marked as default applies.

Disabled modes are skipped. Where two enabled modes could both match, the first one in
the list wins, so move the more specific mode above the general one.

### Application triggers

Applications match on bundle identifier, exactly. You pick them from a list of installed
apps rather than typing a name, so there is nothing to get wrong — but it also means a
mode attached to Visual Studio Code will not fire for a different build of the same
editor.

### Website triggers

Use a hostname such as `github.com` or add a path to limit a mode to one project. A hostname rule covers subdomains. A path matches that path and its children.

| Rule | Current address | Matches |
| --- | --- | --- |
| `github.com` | `gist.github.com/example` | Yes |
| `github.com` | `notgithub.com.example.net` | No |
| `github.com/arcusis` | `github.com/arcusis/Zerm` | Yes |
| `github.com/arcusis` | `github.com/arcusis-tools` | No |

Zerem ignores a leading `www.` and trailing slashes. If you specify a port, it must match. Older free-form rules can still match part of an address. Replace short keywords with hostnames for more predictable results. The local agent interface accepts hostnames with optional ports and paths. Leave out credentials, queries, and fragments.

Reading the active tab's URL uses AppleScript, so macOS will ask for Automation
permission for that browser the first time. Decline it and website triggers simply never
match; application triggers keep working.

Zerem waits at most half a second for the browser to answer, so recording is never held
up. A browser that answers later is treated as if no website matched.

Supported browsers: Safari, Chrome, Edge, Brave, Arc, Opera, Vivaldi, Orion, and Yandex.

## The default mode

One mode can be marked as the default. It is what applies everywhere you have not
configured something more specific. When you have no modes, Zerem creates **General**: the
default, with no triggers, using your global settings.

## Templates

Setup offers three templates, and **From Template** on the Power Modes page adds them
later. Each template is bound only to the matching apps installed on your Mac, and leaves
out apps another mode already uses.

- **Code**: Xcode, Visual Studio Code, Cursor, Zed, Terminal, iTerm, Ghostty, Warp. No
  paragraph formatting and no trailing period. With enhancement on, the Coding prompt.
- **Messages**: Messages, Slack, WhatsApp, Telegram, Discord, Microsoft Teams, Signal. No
  paragraph formatting and no trailing period. With enhancement on, the Chat prompt.
- **Writing**: Mail, Microsoft Outlook, Notes, Pages, Microsoft Word, Notion, Obsidian.
  Paragraph formatting and punctuation kept. With enhancement on, the Default prompt.

Everything else in a template, including the model, language, and output mode, follows
your global settings. Rename, retrigger, or delete template modes like any other.

## What a mode can change

Each of these can stay on **Use global setting** or be set for the mode.

### Transcription

**Model.** A mode used for quick replies can run a small local model while a mode used
for long-form dictation runs a large one. See [models](models.html).

**Language.** **Use global setting** follows the language on the models screen. Pin a
language you will actually speak in that app. **Auto-detect (overrides Settings)** makes
the model guess in that mode's apps even when Settings names one language; on short
phrases it can guess a neighbouring language, such as Arabic for Hebrew. Pinning Hebrew
and then speaking English produces broken Hebrew — that is the speech model doing what it
was told.

### Text

- **Text Formatting** — on or off.
- **Punctuation** — keep punctuation, remove all punctuation, or remove only the trailing
  period.
- **Lowercase** — on or off.

Lowercase plus punctuation removal is a common combination for chat and commit messages.
Punctuation and lowercase exist only here, per mode.

### AI enhancement

**Output.** Instant, Instant + Refine, or Enhanced for this mode. See
[output modes](output-modes.html).

When the output uses AI, a mode can also choose the **AI Provider**, the **AI Model**,
the **Enhancement Prompt**, and whether **Context Awareness** is on. A prompt that
formats email is wrong for a terminal, which is the most common reason to create a mode.
See [AI enhancement](enhancement.html) and
[contextual awareness](contextual-awareness.html).

### Advanced

**Auto Send.** Choose Return, Shift + Return, or Command + Return. Zerem checks that the pasted text reached the focused field before pressing the key. If the field changes or the app cannot confirm insertion, check the destination and send manually. Some editors do not expose enough information to verify the paste.

When Auto Send is enabled, Instant + Refine switches to Enhanced for that recording so refinement finishes before sending.

**Keyboard Shortcut.** Activates the mode and starts recording in one press — useful
when you want a specific mode regardless of where you are.

While the recorder is on screen, ⌥1 through ⌥0 select the first ten enabled modes
directly. ⌘1 through ⌘0 select enhancement prompts.

## Turning Power Mode off

The master toggle in Settings will not switch off while any mode is still enabled — Zerem
tells you to disable or remove the modes first, rather than silently keeping matching
logic running behind a switch that reads off.
