import Foundation
import KeyboardShortcuts
import os
import Testing

@testable import Zerm

/// Thread-safe mock transport for testing `ShaarVoiceCommandExecutor` without sockets,
/// microphone, sound output, or launching Shaar.
private final class MockShaarTransport: ShaarLinkCommandTransport, @unchecked Sendable {
    struct RecordedState {
        var connectAttempts = 0
        var connectSucceedsOnAttempt: Int? = 1
        var spaces: [ShaarLinkClient.SpaceInfo] = []
        var switchedSpaceIDs: [String] = []
        var openedURLs: [String] = []
        var newTabCalls = 0
        var listSpacesCalls = 0
        var switchSpaceSucceeds = true
        var openURLSucceeds = true
        var newTabSucceeds = true
    }

    let state: OSAllocatedUnfairLock<RecordedState>

    init(
        connectSucceedsOnAttempt: Int? = 1,
        spaces: [ShaarLinkClient.SpaceInfo] = []
    ) {
        self.state = OSAllocatedUnfairLock(
            initialState: RecordedState(
                connectSucceedsOnAttempt: connectSucceedsOnAttempt,
                spaces: spaces
            )
        )
    }

    func ensureConnected() async -> Bool {
        state.withLock { state in
            state.connectAttempts += 1
            guard let target = state.connectSucceedsOnAttempt else { return false }
            return state.connectAttempts >= target
        }
    }

    func listSpaces(timeout: TimeInterval) async -> [ShaarLinkClient.SpaceInfo]? {
        state.withLock { state in
            state.listSpacesCalls += 1
            return state.spaces
        }
    }

    func switchSpace(id: String, timeout: TimeInterval) async -> Bool {
        state.withLock { state in
            state.switchedSpaceIDs.append(id)
            return state.switchSpaceSucceeds
        }
    }

    func openURL(_ url: String, timeout: TimeInterval) async -> Bool {
        state.withLock { state in
            state.openedURLs.append(url)
            return state.openURLSucceeds
        }
    }

    func newTab(timeout: TimeInterval) async -> Bool {
        state.withLock { state in
            state.newTabCalls += 1
            return state.newTabSucceeds
        }
    }
}

struct ShaarVoiceCommandTests {
    private static let sampleSpaces: [ShaarLinkClient.SpaceInfo] = [
        .init(id: "11111111-1111-4111-8111-111111111111", name: "Engineering", profileName: "Company", isSelected: true),
        .init(id: "22222222-2222-4222-8222-222222222222", name: "Work", profileName: "Personal", isSelected: false),
        .init(id: "33333333-3333-4333-8333-333333333333", name: "Work", profileName: "Company", isSelected: false),
        .init(id: "44444444-4444-4444-8444-444444444444", name: "עבודה", profileName: "ראשי", isSelected: false),
        .init(id: "55555555-5555-4555-8555-555555555555", name: "משפחה", profileName: "אישי", isSelected: false),
    ]

    // MARK: - Parser: English + Hebrew

    @Test func parsesEnglishAndHebrewNewTabCommands() {
        let phrases = [
            "new tab",
            "Open a new tab.",
            "Please open new tab!",
            "לשונית חדשה",
            "פתח לשונית חדשה",
            "תפתח טאב חדש",
            "בבקשה פתח כרטיסייה חדשה.",
        ]
        for phrase in phrases {
            #expect(ShaarVoiceCommandMatcher.parse(phrase) == .command(.newTab))
        }
    }

    @Test func parsesEnglishAndHebrewSwitchSpaceCommands() {
        #expect(
            ShaarVoiceCommandMatcher.parse("Switch to space Engineering.")
                == .command(.switchSpace(query: "engineering"))
        )
        #expect(
            ShaarVoiceCommandMatcher.parse("Go to the Engineering space")
                == .command(.switchSpace(query: "engineering"))
        )
        #expect(
            ShaarVoiceCommandMatcher.parse("עבור לספייס עבודה")
                == .command(.switchSpace(query: "עבודה"))
        )
        #expect(
            ShaarVoiceCommandMatcher.parse("תעבור למרחב משפחה!")
                == .command(.switchSpace(query: "משפחה"))
        )
        #expect(
            ShaarVoiceCommandMatcher.parse("פתח ספייס עֲבוֹדָה")
                == .command(.switchSpace(query: "עבודה"))
        )
    }

    @Test func parsesEnglishAndHebrewOpenWebsiteCommands() {
        #expect(
            ShaarVoiceCommandMatcher.parse("Open github.com")
                == .command(.openURL(url: "https://github.com"))
        )
        #expect(
            ShaarVoiceCommandMatcher.parse("Open website arcusis dot com")
                == .command(.openURL(url: "https://arcusis.com"))
        )
        #expect(
            ShaarVoiceCommandMatcher.parse("Go to https://arcusis.com/docs")
                == .command(.openURL(url: "https://arcusis.com/docs"))
        )
        #expect(
            ShaarVoiceCommandMatcher.parse("פתח אתר ynet.co.il")
                == .command(.openURL(url: "https://ynet.co.il"))
        )
        #expect(
            ShaarVoiceCommandMatcher.parse("תפתח גוגל")
                == .command(.openURL(url: "https://www.google.com"))
        )
        #expect(
            ShaarVoiceCommandMatcher.parse("תיכנס לוואטסאפ")
                == .command(.openURL(url: "https://web.whatsapp.com"))
        )
    }

    @Test func rejectsDisallowedDestructiveAndSettingsCommands() {
        let disallowed = [
            "Close tab",
            "Delete history",
            "Send message",
            "Open settings",
            "סגור לשונית",
            "מחק היסטוריה",
            "שלח הודעה",
            "הגדרות",
        ]
        for phrase in disallowed {
            #expect(ShaarVoiceCommandMatcher.parse(phrase) == .disallowed(understood: phrase))
        }
    }

    @Test func rejectsNonHTTPURLSchemesAndUnknownSiteWords() {
        #expect(ShaarVoiceCommandMatcher.resolveWebsiteURL(from: "file:///etc/passwd") == nil)
        #expect(ShaarVoiceCommandMatcher.resolveWebsiteURL(from: "javascript:alert(1)") == nil)
        #expect(ShaarVoiceCommandMatcher.resolveWebsiteURL(from: "ftp://example.com") == nil)
        #expect(
            ShaarVoiceCommandMatcher.parse("Open something random that is not a site")
                == .noMatch(understood: "Open something random that is not a site")
        )
    }

    // MARK: - Space Matching: Strict Exact-1-Match + Unclear Pronunciation

    @Test func matchesExactAndUnclearPronunciationSpacesWhenUnique() {
        // Exact English
        #expect(
            ShaarVoiceCommandMatcher.matchSpace(query: "Engineering", in: Self.sampleSpaces)
                == .matched(Self.sampleSpaces[0])
        )
        // Unclear speech (edit distance 1)
        #expect(
            ShaarVoiceCommandMatcher.matchSpace(query: "Engineerin", in: Self.sampleSpaces)
                == .matched(Self.sampleSpaces[0])
        )
        // Exact Hebrew
        #expect(
            ShaarVoiceCommandMatcher.matchSpace(query: "עבודה", in: Self.sampleSpaces)
                == .matched(Self.sampleSpaces[3])
        )
        // Unclear Hebrew pronunciation (edit distance 1)
        #expect(
            ShaarVoiceCommandMatcher.matchSpace(query: "עבוד", in: Self.sampleSpaces)
                == .matched(Self.sampleSpaces[3])
        )
        // Disambiguated by profile name
        #expect(
            ShaarVoiceCommandMatcher.matchSpace(query: "Work Company", in: Self.sampleSpaces)
                == .matched(Self.sampleSpaces[2])
        )
    }

    @Test func refusesAmbiguousAndZeroMatchSpaces() {
        // Duplicate Space name across profiles -> ambiguous (2 matches)
        let ambiguous = ShaarVoiceCommandMatcher.matchSpace(query: "Work", in: Self.sampleSpaces)
        #expect(ambiguous == .ambiguous([Self.sampleSpaces[1], Self.sampleSpaces[2]]))

        // Fuzzy tie between two short names -> ambiguous
        let tiedSpaces: [ShaarLinkClient.SpaceInfo] = [
            .init(id: "a", name: "Dev", profileName: "P1", isSelected: false),
            .init(id: "b", name: "Den", profileName: "P2", isSelected: false),
        ]
        #expect(ShaarVoiceCommandMatcher.matchSpace(query: "Deb", in: tiedSpaces) == .ambiguous(tiedSpaces))

        // 0 matches
        #expect(ShaarVoiceCommandMatcher.matchSpace(query: "Finance", in: Self.sampleSpaces) == .noMatch)
    }

    // MARK: - Executor: Disambiguation, Localized EN+HE Errors, Auto-Launch & Retry

    @Test func executorRefusesAmbiguousSpaceAndReturnsLocalizedENAndHEErrors() async {
        let transport = MockShaarTransport(connectSucceedsOnAttempt: 1, spaces: Self.sampleSpaces)
        let executor = ShaarVoiceCommandExecutor(
            transport: transport,
            isShaarInstalled: { true },
            isShaarRunning: { true },
            launchShaar: { false },
            sleep: { _ in },
            connectRetryDelays: [0.01]
        )

        let outcome = await executor.execute(transcript: "Switch to space Work")
        guard case .failed(let error) = outcome else {
            Issue.record("Expected ambiguous failure, got \(outcome)")
            return
        }
        #expect(
            error
                == .ambiguousSpace(
                    understood: "Switch to space Work",
                    query: "work",
                    candidates: ["Work (Personal)", "Work (Company)"]
                )
        )
        #expect(transport.state.withLock { $0.switchedSpaceIDs }.isEmpty)

        let enMsg = error.localizedMessage(language: .english)
        let heMsg = error.localizedMessage(language: .hebrew)
        #expect(enMsg.contains("Switch to space Work"))
        #expect(enMsg.contains("Work (Personal)"))
        #expect(heMsg.contains("Switch to space Work"))
        #expect(heMsg.contains("לא בוצעה פעולה"))
    }

    @Test func executorRefusesZeroMatchSpaceAndDoesNothing() async {
        let transport = MockShaarTransport(connectSucceedsOnAttempt: 1, spaces: Self.sampleSpaces)
        let executor = ShaarVoiceCommandExecutor(
            transport: transport,
            isShaarInstalled: { true },
            isShaarRunning: { true },
            launchShaar: { false },
            sleep: { _ in },
            connectRetryDelays: [0.01]
        )

        let outcome = await executor.execute(transcript: "עבור לספייס כספים")
        guard case .failed(let error) = outcome else {
            Issue.record("Expected spaceNotFound failure, got \(outcome)")
            return
        }
        #expect(error == .spaceNotFound(understood: "עבור לספייס כספים", query: "כספים"))
        #expect(transport.state.withLock { $0.switchedSpaceIDs }.isEmpty)
        #expect(error.localizedMessage(language: .hebrew).contains("עבור לספייס כספים"))
        #expect(error.localizedMessage(language: .english).contains("עבור לספייס כספים"))
    }

    @Test func executorAutoLaunchesShaarAndRetriesUntilReachable() async {
        // Initial ensureConnected() fails (attempt 1); after launch + 2 retries (attempt 3), succeeds.
        let transport = MockShaarTransport(connectSucceedsOnAttempt: 3, spaces: Self.sampleSpaces)
        let launchedCounter = OSAllocatedUnfairLock(initialState: 0)
        let sleepCalls = OSAllocatedUnfairLock(initialState: [TimeInterval]())

        let executor = ShaarVoiceCommandExecutor(
            transport: transport,
            isShaarInstalled: { true },
            isShaarRunning: { false },
            launchShaar: {
                launchedCounter.withLock { $0 += 1 }
                return true
            },
            sleep: { delay in
                sleepCalls.withLock { $0.append(delay) }
            },
            connectRetryDelays: [0.1, 0.2, 0.5]
        )

        let outcome = await executor.execute(transcript: "Switch to space Engineering")
        #expect(outcome == .executed(.switchedSpace(name: "Engineering", profileName: "Company")))
        #expect(launchedCounter.withLock { $0 } == 1)
        #expect(sleepCalls.withLock { $0 } == [0.1, 0.2])
        #expect(transport.state.withLock { $0.switchedSpaceIDs } == ["11111111-1111-4111-8111-111111111111"])
    }

    @Test func executorDoesNotLaunchShaarWhenCommandFailsLocalParsing() async {
        let transport = MockShaarTransport(connectSucceedsOnAttempt: nil)
        let launchedCounter = OSAllocatedUnfairLock(initialState: 0)

        let executor = ShaarVoiceCommandExecutor(
            transport: transport,
            isShaarInstalled: { true },
            isShaarRunning: { false },
            launchShaar: {
                launchedCounter.withLock { $0 += 1 }
                return true
            },
            sleep: { _ in },
            connectRetryDelays: [0.01]
        )

        let outcome = await executor.execute(transcript: "Close tab")
        #expect(outcome == .failed(.disallowedCommand(understood: "Close tab")))
        #expect(launchedCounter.withLock { $0 } == 0)
        #expect(transport.state.withLock { $0.connectAttempts } == 0)
    }

    @Test func executorFailsCleanlyWhenShaarIsNotInstalledOrUnreachable() async {
        let notInstalledTransport = MockShaarTransport(connectSucceedsOnAttempt: nil)
        let notInstalledExecutor = ShaarVoiceCommandExecutor(
            transport: notInstalledTransport,
            isShaarInstalled: { false },
            isShaarRunning: { false },
            launchShaar: { true },
            sleep: { _ in },
            connectRetryDelays: [0.01]
        )
        #expect(await notInstalledExecutor.execute(transcript: "new tab") == .failed(.shaarNotInstalled))

        let unreachableTransport = MockShaarTransport(connectSucceedsOnAttempt: nil)
        let unreachableExecutor = ShaarVoiceCommandExecutor(
            transport: unreachableTransport,
            isShaarInstalled: { true },
            isShaarRunning: { false },
            launchShaar: { true },
            sleep: { _ in },
            connectRetryDelays: [0.01, 0.02]
        )
        #expect(await unreachableExecutor.execute(transcript: "new tab") == .failed(.shaarUnavailable))
        #expect(unreachableTransport.state.withLock { $0.connectAttempts } == 3)
    }

    // MARK: - Shortcut Visibility & Non-Collision

    @Test func voiceCommandShortcutVisibilityReflectsShaarInstallation() {
        let installed = ShaarInstallation.shouldShowVoiceCommandShortcut { bundleID in
            bundleID == ShaarLinkClient.shaarBundleIdentifier
                ? URL(fileURLWithPath: "/Applications/Shaar.app")
                : nil
        }
        let uninstalled = ShaarInstallation.shouldShowVoiceCommandShortcut { _ in nil }

        #expect(installed == true)
        #expect(uninstalled == false)
    }

    @Test func voiceCommandDefaultShortcutDoesNotCollideWithReadAloudOrClipboard() {
        let voiceCommand = KeyboardShortcuts.Name.shaarVoiceCommand.initialShortcut
        let readAloud = KeyboardShortcuts.Name.readSelectedTextAloud.initialShortcut
        let clipboardOpen = KeyboardShortcuts.Name.openClipboardHistory.initialShortcut
        let clipboardPaste = KeyboardShortcuts.Name.pasteNextClipboardItemFormatted.initialShortcut

        #expect(voiceCommand == KeyboardShortcuts.Shortcut(.s, modifiers: [.control, .option]))
        #expect(readAloud == KeyboardShortcuts.Shortcut(.r, modifiers: [.control, .option]))
        #expect(voiceCommand != readAloud)
        #expect(voiceCommand != clipboardOpen)
        #expect(voiceCommand != clipboardPaste)
    }
}
