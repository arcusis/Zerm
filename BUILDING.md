# Building Zerm

## Development build

Use an Apple silicon Mac with Xcode, Git, Python 3, and CMake. The app targets macOS 14.4 or later. Check [CI](https://github.com/arcusis/Zerm/blob/Production/.github/workflows/ci.yml) for the Xcode and macOS versions used to build the project.

```bash
git clone https://github.com/arcusis/Zerm.git
cd Zerm
make dev-app
```

The development app lives at `.dev-build/Zerm Dev.app`. Its separate bundle identifier allows you to test alongside the installed release. The first build downloads and builds pinned versions of whisper.cpp, sherpa-onnx, and llama.cpp under `~/Zerm-Dependencies`.

### Makefile commands

- `make check` checks for Git, Xcode, and Swift.
- `make setup` prepares the three native dependencies.
- `make build` builds the Debug configuration.
- `make test` runs the unit suite with the development bundle identifier.
- `make local` replaces `~/Downloads/Zerm.app` with an ad hoc signed build.
- `make install` replaces the copy in `/Applications`.
- `make help` lists additional targets.

## Building in Xcode

Run `make setup` before opening `Zerm.xcodeproj`. The project already links the native frameworks under `~/Zerm-Dependencies`. Select the Zerm scheme and a Mac destination. If you keep the native dependencies elsewhere, set `ZERM_DEPS_DIR` to that directory.

For a local build without a Developer ID certificate, use `make dev-app`. It uses `LocalBuild.xcconfig`, local entitlements, and the `LOCAL_BUILD` compilation condition. CloudKit is disabled in this configuration.

## Building a Release (Maintainers)

Sign the app and installer with Developer ID, notarize both, and verify the packaged app before publishing.

Requirements on the release machine:

- The `Developer ID Application: Arcusis LTD (F9Z784RA6D)` certificate in the login keychain
- One-time notarization credential setup:

```bash
xcrun notarytool store-credentials zerm-notary \
  --key ~/.appstoreconnect/private_keys/AuthKey_<KEY-ID>.p8 \
  --key-id <KEY-ID> \
  --issuer <ISSUER-UUID>
```

The issuer UUID is shown in App Store Connect under
**Users and Access → Integrations → App Store Connect API**.

Place the Sparkle signing key at `~/.zerm/sparkle_eddsa_private.key` or set `SPARKLE_PRIVATE_KEY_FILE` to its path. Keep signing material outside the checkout. Write the update dialog text as HTML list items in `release-notes/<release-label>.html`. The script rejects missing or empty notes.

If two valid certificates have the same name, use `security find-identity -v -p codesigning` and set `SIGN_IDENTITY` to the intended Developer ID certificate fingerprint. The release script stops on ambiguous names.

Build the release on the signing Mac. For isolated native dependencies, use `make release DEPS_DIR=/absolute/path/to/dependencies`. The direct script checks the pinned frameworks under `ZERM_DEPS_DIR` before building.

```bash
make release            # or: scripts/release.sh
```

This builds the Release configuration, signs the app with Developer ID and the
hardened runtime, notarizes app and DMG with Apple, staples the tickets, and
verifies the result with `spctl`. It exports both exact GitHub Release assets in
the repo root: `Zerm_<release-label>_aarch64.dmg` and the Sparkle enclosure
`Zerm-<release-label>-macos.zip`. Upload both with the command printed by the
script.

By default the release label is the Xcode project's `MARKETING_VERSION` and the
tag is `v<MARKETING_VERSION>`. If the approved GitHub release needs a distinct
three- or four-component label, set both explicitly:

```bash
RELEASE_LABEL=A.B.C.D RELEASE_TAG=vA.B.C.D scripts/release.sh
```

This changes the GitHub tag, filenames, appcast title and enclosure URL only.
The app and `sparkle:shortVersionString` still use Apple's three-component
`MARKETING_VERSION`; `sparkle:version` uses the strictly increasing
`CURRENT_PROJECT_VERSION`, which controls update ordering. The script rejects a
noncanonical tag/label pair or a build number that is not newer than the current
published appcast.

To sign and notarize a Release app built on the build Mac without rebuilding
on the signing Mac, copy the app outside `.release-build/packaging` and run the script
directly (not through `make release`, whose `setup` prerequisite builds native
dependencies):

```bash
PREBUILT_APP=/path/to/Zerm.app \
  RELEASE_LABEL=A.B.C.D RELEASE_TAG=vA.B.C.D \
  scripts/release.sh
```

To keep the installer background renderer on the build Mac too, render
`scripts/make-dmg-background.swift` there and pass its PNG to the signing machine
with `PREBUILT_DMG_BACKGROUND=/path/to/background.png`. To avoid Swift compilation
on the signing machine, also build `swiftc scripts/verify-update.swift -o verify-update`
on the build Mac and supply `VERIFY_UPDATE_BIN=/path/to/verify-update`.
For headless packaging set `DMGBUILD_BIN` to the absolute path of a dmgbuild 2.0.0
executable in a virtual environment. This writes the installer layout without Finder.

The script fails before signing if the bundle identifier, project version,
build number or arm64 executable does not match, and validates the staged copy
again. Sparkle signing material and release notes are mandatory for a real run.

`SKIP_NOTARIZE=1 scripts/release.sh` does a packaging run without notarization. It still signs artifacts and writes local appcasts. Do not distribute its output.

### Validate a draft

1. Review the generated `docs/appcast.xml` and matching root `appcast.xml`. Include both with the release source. Keep the DMG, ZIP, and signing credentials out of Git.
2. Tag the reviewed revision and create a draft GitHub Release. Upload both assets using the exact filenames printed by the script.
3. Run the Release workflow manually against the draft tag. It checks asset names, appcast metadata, project versions, ZIP length, Ed25519 signature, and archived bundle identity. The signature check uses the public key from the tagged project.
4. Confirm the installer and update work on a test Mac before publishing. Publish the feed only after the referenced ZIP is available to users.
5. After publication, deploy the updated site to Cloudflare and run **Legacy links and updater feeds** on Production. Confirm that the [current](https://zerm.arcusis.com/appcast.xml), [2.9.0](https://zerem.arcusis.com/appcast.xml) and [legacy](https://arcusis.github.io/Zerm/appcast.xml) feeds serve the same signed archive. The 2.9.0 feed host must answer `/appcast.xml` and `/announcements.json` with a 200, not a redirect. The legacy workflow keeps the previous feed in place on a push if the new ZIP is still private.

### Update the changelog

The website generator reads published GitHub Releases and refreshes the changelog and homepage download links. After publication, regenerate the site, inspect the diff, and open a pull request against Production if changes remain.

```bash
node scripts/build-site.mjs
git diff -- docs/
```

The Release workflow reports changes to generated pages. Maintainers review them through the normal pull request process.

## Troubleshooting

If Xcode cannot find a native framework, check the selected toolchain with `xcodebuild -version` and run `make setup` again. Confirm that `ZERM_DEPS_DIR` points to the same location in Xcode and the Makefile. For unresolved build failures, include the macOS version, Xcode version, and first relevant error in a [bug report](https://github.com/arcusis/Zerm/issues). Remove personal paths, credentials, and transcript content before posting logs.
