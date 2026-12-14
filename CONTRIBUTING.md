# Contributing to Zerem

Bug reports and feature requests are welcome in [GitHub Issues](https://github.com/arcusis/Zerm/issues/new/choose). Please search existing issues first. The project does not accept external pull requests. You can fork Zerem and build it for your own use under the [license](LICENSE).

Please follow the [Code of Conduct](CODE_OF_CONDUCT.md).

## Reporting problems

Include the app and macOS versions, model, language, relevant Power Mode and steps to reproduce. Describe what you expected and what happened. For dictation issues, distinguish text in History from text inserted in the target app.

Use synthetic examples. Remove transcripts, clipboard contents, credentials, account details and local paths from screenshots and log excerpts. Keep security-sensitive reports out of public issues.

## Local development

Follow [Building Zerem](BUILDING.md) for prerequisites. Start with `make dev-app` for an isolated development build. Run `make test` for native tests and `make test-tools` for repository tooling. See the [engineering notebook](Notebook/_INDEX_Main.md) for subsystem notes and verification limits.

Use `make lint-swift` to check Swift style and `make format-swift` to apply it. Both use Xcode’s `swift-format` with the repository configuration and skip the upstream Sherpa binding. The formatting baseline uses swift-format 6.4.4. Check `xcrun swift-format --version` if a different Xcode produces unrelated changes.

## Maintainer review

Use signed commits and open a pull request against `Production`. Describe the affected behavior, include regression evidence, and call out changes to stored data or permissions. Record skipped checks and any hardware or provider verification still required. Release signing and publication are separate steps.
