# Zerm data boundaries

## Local agent access

When enabled, other processes in the same login session can read Power Mode summaries, application and website rules, installed enhancement models and output timing. Keep access off on untrusted sessions. Zerm asks for approval for each edit. The interface excludes transcripts, prompts and credentials.

To verify an integration, use a disposable mode in an isolated profile. Read its settings, reject an edit and read them again. Approve a different edit and verify the changed field and unchanged assignments after relaunch. Disable access and confirm reads stop. See [CLI examples](../README.md#local-power-mode-access).

## Clipboard and text insertion

Use synthetic input for clipboard and dictation tests. Check retention with imported payloads as well as newly copied items. Confirm retained items are readable after reopening the store. Check both History and the destination field when testing refinement. If the model repeats marked context or instructions, verify that private prompt text never reaches the destination.

## Development and cleanup

Use [[Zerm Dev Build Isolation]] for development. A separate bundle identifier does not isolate the system clipboard or the frontmost application. Run paste tests in a disposable document. Keep signed packages, rollback copies and shared dependencies separate from disposable build output. See [[Zerm Verification Workflow]].
