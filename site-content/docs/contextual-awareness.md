---
title: Contextual awareness
eyebrow: Privacy
summary: The two optional context sources — clipboard and screen — and exactly what each one sends.
---

An [enhancement](enhancement.html) prompt does better work when it knows what you are
writing about. Zerem can supply two kinds of context, each optional and each off unless
you switch it on in Enhancement settings.

Instant skips enhancement context. Enhanced and Instant + Refine can use clipboard context. To include screen text during background refinement, enable both **Screen Context** and **Allow screen context in Instant + Refine**. The second option is off by default.

![Context settings](img/contextual-awareness.png)

## Clipboard context

The current contents of your clipboard are passed to the model.

Useful when you have just copied the thing you are replying to. Off by default.

The clipboard is read at the moment the recording starts, and only when that dictation
can use AI. The captured value is cleared once the enhancement finishes.

## Screen context

Text visible on your screen is captured and passed to the model.

This is the broader of the two, and the one to think about before enabling. It reads
what is on screen rather than what you chose to share, which means it may include
whatever else happens to be visible.

Zerem starts screen capture when recording begins if the chosen mode allows it. It extracts text from the image and includes available text in the enhancement request. A cloud provider can receive that text, including private information visible on screen.

**Permission:** requires Screen Recording. macOS often needs Zerem fully quit and
reopened before a fresh grant takes effect — see [permissions](permissions.html).

A recording switched to Enhanced mid-way with ⌘E does not get screen context, because
the screen is only read at the start.

## Per Power Mode

A [Power Mode](power-mode.html) can turn screen context — **Context Awareness** in the
mode editor — on or off for its apps and websites, or leave it on your global setting.
Enable it only where it earns its keep.

## Where the context goes

Context is added to the system message sent to your enhancement provider, in labelled
sections alongside the transcript. That means:

- With the **On-Device** provider, context never leaves your Mac.
- With **Ollama** or a **Local CLI**, it goes to whatever you are running locally.
- With a **cloud provider**, it goes to that provider along with the transcript.

If you enable screen context, know which provider you are pointing it at.

## Vocabulary

Your [dictionary](dictionary.html) vocabulary is also included whenever enhancement
runs, as spelling guidance. It is a fixed list you wrote yourself, not captured content,
and it has no permission or switch of its own.

## Turning it all off

Set the output mode to **Instant**. This skips AI enhancement. Your selected speech model still processes the audio. Choose a local speech model to keep transcription on your Mac.
