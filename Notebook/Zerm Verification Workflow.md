# Zerm Verification Workflow

## Local checks

Follow [Building Zerm](../BUILDING.md) for prerequisites.

```sh
make dev-app
make test
make test-tools
```

Use `make dev` to launch the development app. Check the bundle identifier (`com.arcusis.zerm.dev`) before exercising stateful features. Reserve `make local` and `make install` for deliberate packaging or replacement. Installation can interrupt a running app and reset permissions. See [[Zerm Data Boundaries]].

## Core Smoke Test

1. Press hotkey → mini recorder appears and start sound plays
2. Speak a phrase → release hotkey
3. Transcription appears and is pasted at cursor
4. Open Settings → all sections load without crash
5. Toggle "Hide Dock Icon" → window hides; click Settings from menu bar → window reappears
6. Power Mode → configure a browser URL trigger → open that URL → verify prompt applies

## Runtime Gate

1. Simulate built-in speaker, wired, Bluetooth/AirPods, USB headset, unknown and disconnect routes. Dictation must continue, and "skip mute with headphones" must follow the confirmed route.
2. Run keyboard-only, VoiceOver/accessibility, Reduce Motion, dark/high-contrast, narrow/full-screen, English, Hebrew and RTL UI flows.
3. Install the resulting app on the Office Mac and repeat the no-microphone-safe flows. Record the exact build and test artifacts before release.

The Meeting Recording gate was retired with the Meetings module in 2.8.6.

An Office Mac `build-for-testing` success proves that the UI-test bundle links; it does not prove that UI tests executed. XCTest automation requires an unlocked Aqua session and the user-granted automation permission for Xcode's test runner. Record the `.xcresult` from an executed run. The no-microphone Office Mac can cover injected capture, deterministic fixtures and failure paths, but final release acceptance still needs real microphone input plus wired, AirPods/Bluetooth and USB-headset route/disconnect checks. VoiceOver, keyboard-only, Reduce Motion, contrast, English/Hebrew and RTL remain runtime gates rather than compile-time claims.

## Release Packaging Without a Local Rebuild

Copy the Office-built unsigned Release app to the signing Mac, outside `.release-build/packaging`, then run:

```bash
PREBUILT_APP=/path/to/Zerm.app \
  RELEASE_LABEL=A.B.C.D RELEASE_TAG=vA.B.C.D \
  scripts/release.sh
```

This validates the app's bundle identifier, version, build and arm64 executable before and after staging; signs and notarizes the copy; and exports both `Zerm_<release-label>_aarch64.dmg` and `Zerm-<release-label>-macos.zip`. Omit `RELEASE_LABEL` and `RELEASE_TAG` when the GitHub label should match the bundle version. A distinct label affects only the tag, asset names and appcast presentation/URL; the bundle version remains Apple's three-component form and the strictly increasing build controls Sparkle ordering. Packaging is not complete until both assets exist, the appcast enclosure has a valid Sparkle signature, Gatekeeper assessment succeeds, the manual Release workflow validates the draft tag, and the installed quarantined build passes the runtime matrix. Do not use `make release` for this path: its `setup` prerequisite is a local build/dependency workflow.

## CI

[CI](../.github/workflows/ci.yml) runs on pull requests, pushes to Production and main, a weekly schedule and manual dispatch. It builds the native test targets and runs unit and clipboard scale tests separately. Check website and release validation results alongside the native jobs.

A green build leaves microphone routes, UI automation, Developer ID signing, notarization, installation and updates from a public version to verify separately.

Related notes include [[Zerm Overview]] and [[Zerm Setup And Permissions]].
