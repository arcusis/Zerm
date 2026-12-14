---
title: Output modes
eyebrow: Dictation
summary: Instant, Instant + Refine, and Enhanced — what each one does to the text, and when the difference actually shows.
---

Choose **Output** at the top of Enhancement. This setting controls what happens after speech recognition. To keep audio on your Mac, also select a [local transcription model](models.html).

## Instant

Zerem pastes the transcript without asking an enhancement model to rewrite it. Local cleanup, [vocabulary and word replacements](dictionary.html), and formatting still apply. Choose Instant when you want to edit the words yourself.

## Instant + Refine

Choose Instant and enable **Refine after pasting**. Select an enhancement provider and download its model or configure its credentials. Zerem pastes first, then asks the model to improve the text in the background.

### When the text stays unchanged

In-place refinement needs a text field that supports macOS Accessibility edits. Zerem checks that the original insertion is still safe to replace. If you move to another field or edit the text, the original paste may stay in place. Check History for the refined version.

Terminals, browser editors, and some Electron apps may not allow replacement. Choose Enhanced if you need one final paste in those apps. If no refinement appears in History, check your model and [enhancement settings](enhancement.html).

## Enhanced

Zerem waits for the model before pasting. If enhancement times out, Zerem falls back to the transcript. The default timeout is 15 seconds per attempt. See [timeout and retry settings](enhancement.html).

Enhanced and Instant + Refine can use [screen context](contextual-awareness.html). Background refinement requires a separate opt-in.

## Choosing

| | Text appears | AI improves it | Good for |
| --- | --- | --- | --- |
| **Instant** | immediately | never | short messages and manual editing |
| **Instant + Refine** | immediately | afterwards, in supported fields | everyday dictation |
| **Enhanced** | after the model | before you see it | when the first paste must already be final |

The mode is a global setting. A [Power Mode](power-mode.html) can choose a different
output for one app or website, and ⌘E in the recorder switches between Instant and your
AI mode for a single recording — see
[enhancement shortcuts](enhancement-shortcuts.html).

With **Auto Send**, Zerem uses Enhanced in place of Instant + Refine. If Zerem cannot verify insertion, check the destination and send manually.
