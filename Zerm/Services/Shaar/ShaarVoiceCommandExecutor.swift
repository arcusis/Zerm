import AppKit
import Foundation
import os

/// Language override used when formatting voice command feedback for unit tests.
enum ShaarVoiceCommandMessageLanguage: Sendable {
    case english
    case hebrew
}

/// Completed action executed in Shaar.
enum ShaarVoiceCommandExecutedAction: Equatable, Sendable {
    case switchedSpace(name: String, profileName: String)
    case openedURL(String)
    case openedNewTab

    func localizedMessage(language: ShaarVoiceCommandMessageLanguage? = nil) -> String {
        switch self {
        case .switchedSpace(let name, _):
            switch language {
            case .english:
                return "Switched Shaar to Space \"\(name)\""
            case .hebrew:
                return "עבר ב-Shaar למרחב \"\(name)\""
            case nil:
                return String(
                    format: String(localized: "Switched Shaar to Space \"%@\""),
                    name
                )
            }
        case .openedURL(let url):
            switch language {
            case .english:
                return "Opened \(url) in Shaar"
            case .hebrew:
                return "נפתח \(url) ב-Shaar"
            case nil:
                return String(
                    format: String(localized: "Opened %@ in Shaar"),
                    url
                )
            }
        case .openedNewTab:
            switch language {
            case .english:
                return "Opened a new tab in Shaar"
            case .hebrew:
                return "נפתחה לשונית חדשה ב-Shaar"
            case nil:
                return String(localized: "Opened a new tab in Shaar")
            }
        }
    }
}

/// Error returned when a Shaar voice command cannot be executed.
/// Every parsing/disambiguation error reports what was understood and performs no action.
enum ShaarVoiceCommandError: Equatable, Sendable {
    case emptyTranscript
    case disallowedCommand(understood: String)
    case unrecognizedCommand(understood: String)
    case spaceNotFound(understood: String, query: String)
    case ambiguousSpace(understood: String, query: String, candidates: [String])
    case shaarNotInstalled
    case shaarLaunchFailed
    case shaarUnavailable
    case commandExecutionFailed(understood: String)

    func localizedMessage(language: ShaarVoiceCommandMessageLanguage? = nil) -> String {
        switch self {
        case .emptyTranscript:
            switch language {
            case .english:
                return "No voice command was heard."
            case .hebrew:
                return "לא נשמעה פקודה קולית."
            case nil:
                return String(localized: "No voice command was heard.")
            }
        case .disallowedCommand(let understood):
            switch language {
            case .english:
                return "Understood \"\(understood)\" — that command is not allowed."
            case .hebrew:
                return "זוהה \"\(understood)\" — פקודה זו אינה מותרת."
            case nil:
                return String(
                    format: String(localized: "Understood \"%@\" — that command is not allowed."),
                    understood
                )
            }
        case .unrecognizedCommand(let understood):
            switch language {
            case .english:
                return "Understood \"\(understood)\" — no matching Shaar command."
            case .hebrew:
                return "זוהה \"\(understood)\" — לא נמצאה פקודת Shaar תואמת."
            case nil:
                return String(
                    format: String(localized: "Understood \"%@\" — no matching Shaar command."),
                    understood
                )
            }
        case .spaceNotFound(let understood, _):
            switch language {
            case .english:
                return "Understood \"\(understood)\" — no matching Space found in Shaar."
            case .hebrew:
                return "זוהה \"\(understood)\" — לא נמצא מרחב תואם ב-Shaar."
            case nil:
                return String(
                    format: String(localized: "Understood \"%@\" — no matching Space found in Shaar."),
                    understood
                )
            }
        case .ambiguousSpace(let understood, _, let candidates):
            let list = candidates.joined(separator: ", ")
            switch language {
            case .english:
                return "Understood \"\(understood)\" — multiple Spaces match (\(list)). Nothing changed."
            case .hebrew:
                return "זוהה \"\(understood)\" — נמצאו כמה מרחבים תואמים (\(list)). לא בוצעה פעולה."
            case nil:
                return String(
                    format: String(
                        localized: "Understood \"%@\" — multiple Spaces match (%@). Nothing changed."),
                    understood,
                    list
                )
            }
        case .shaarNotInstalled:
            switch language {
            case .english:
                return "Shaar is not installed on this Mac."
            case .hebrew:
                return "Shaar אינו מותקן ב-Mac זה."
            case nil:
                return String(localized: "Shaar is not installed on this Mac.")
            }
        case .shaarLaunchFailed:
            switch language {
            case .english:
                return "Could not open Shaar."
            case .hebrew:
                return "לא ניתן לפתוח את Shaar."
            case nil:
                return String(localized: "Could not open Shaar.")
            }
        case .shaarUnavailable:
            switch language {
            case .english:
                return "Could not connect to Shaar."
            case .hebrew:
                return "לא ניתן להתחבר ל-Shaar."
            case nil:
                return String(localized: "Could not connect to Shaar.")
            }
        case .commandExecutionFailed(let understood):
            switch language {
            case .english:
                return "Understood \"\(understood)\" — Shaar could not complete the command."
            case .hebrew:
                return "זוהה \"\(understood)\" — Shaar לא הצליח לבצע את הפקודה."
            case nil:
                return String(
                    format: String(localized: "Understood \"%@\" — Shaar could not complete the command."),
                    understood
                )
            }
        }
    }
}

/// Outcome of executing a spoken Shaar voice command.
enum ShaarVoiceCommandOutcome: Equatable, Sendable {
    case executed(ShaarVoiceCommandExecutedAction)
    case failed(ShaarVoiceCommandError)
}

/// Executes deterministic Shaar voice commands, auto-launching Shaar if needed and enforcing
/// strict single-match disambiguation.
final class ShaarVoiceCommandExecutor: Sendable {
    static let shared = ShaarVoiceCommandExecutor()
    static let defaultConnectRetryDelays: [TimeInterval] = [0.25, 0.5, 1.0, 1.5, 2.0]
    static let defaultCommandTimeout: TimeInterval = 2.0

    private let transport: any ShaarLinkCommandTransport
    private let isShaarInstalled: @Sendable () -> Bool
    private let isShaarRunning: @Sendable () -> Bool
    private let launchShaar: @Sendable () async -> Bool
    private let sleep: @Sendable (TimeInterval) async -> Void
    private let connectRetryDelays: [TimeInterval]
    private let commandTimeout: TimeInterval
    private let logger = Logger(subsystem: "com.arcusis.zerm", category: "ShaarVoiceCommands")

    init(
        transport: any ShaarLinkCommandTransport = ShaarLinkClient.shared,
        isShaarInstalled: @escaping @Sendable () -> Bool = { ShaarInstallation.isInstalled() },
        isShaarRunning: @escaping @Sendable () -> Bool = {
            NSWorkspace.shared.runningApplications.contains {
                $0.bundleIdentifier == ShaarLinkClient.shaarBundleIdentifier
            }
        },
        launchShaar: @escaping @Sendable () async -> Bool = {
            await ShaarVoiceCommandExecutor.defaultLaunchShaar()
        },
        sleep: @escaping @Sendable (TimeInterval) async -> Void = { delay in
            let ns = UInt64(max(0, delay) * 1_000_000_000)
            try? await Task.sleep(nanoseconds: ns)
        },
        connectRetryDelays: [TimeInterval] = ShaarVoiceCommandExecutor.defaultConnectRetryDelays,
        commandTimeout: TimeInterval = ShaarVoiceCommandExecutor.defaultCommandTimeout
    ) {
        self.transport = transport
        self.isShaarInstalled = isShaarInstalled
        self.isShaarRunning = isShaarRunning
        self.launchShaar = launchShaar
        self.sleep = sleep
        self.connectRetryDelays = connectRetryDelays
        self.commandTimeout = commandTimeout
    }

    /// Parses and executes a voice command transcript against Shaar.
    func execute(transcript: String) async -> ShaarVoiceCommandOutcome {
        let trimmed = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return .failed(.emptyTranscript)
        }

        // Parse locally first so unrecognized or disallowed phrases never launch Shaar.
        let intent: ShaarVoiceCommandIntent
        switch ShaarVoiceCommandMatcher.parse(trimmed) {
        case .command(let parsed):
            intent = parsed
        case .disallowed(let understood):
            return .failed(.disallowedCommand(understood: understood))
        case .noMatch(let understood):
            return .failed(.unrecognizedCommand(understood: understood))
        }

        if let connectionError = await ensureShaarConnected() {
            return .failed(connectionError)
        }

        switch intent {
        case .newTab:
            let ok = await transport.newTab(timeout: commandTimeout)
            return ok
                ? .executed(.openedNewTab)
                : .failed(.commandExecutionFailed(understood: trimmed))

        case .openURL(let url):
            let ok = await transport.openURL(url, timeout: commandTimeout)
            return ok
                ? .executed(.openedURL(url))
                : .failed(.commandExecutionFailed(understood: trimmed))

        case .switchSpace(let query, let allowFuzzy):
            return await executeSwitchSpace(query: query, allowFuzzy: allowFuzzy, understood: trimmed)
        }
    }

    private func executeSwitchSpace(
        query: String,
        allowFuzzy: Bool,
        understood: String
    ) async -> ShaarVoiceCommandOutcome {
        guard let spaces = await transport.listSpaces(timeout: commandTimeout) else {
            return .failed(.shaarUnavailable)
        }

        switch ShaarVoiceCommandMatcher.matchSpace(query: query, in: spaces, allowFuzzy: allowFuzzy) {
        case .matched(let space):
            let ok = await transport.switchSpace(id: space.id, timeout: commandTimeout)
            return ok
                ? .executed(.switchedSpace(name: space.name, profileName: space.profileName))
                : .failed(.commandExecutionFailed(understood: understood))

        case .noMatch:
            return .failed(.spaceNotFound(understood: understood, query: query))

        case .ambiguous(let candidates):
            let names = candidates.map { space in
                space.profileName.isEmpty ? space.name : "\(space.name) (\(space.profileName))"
            }
            return .failed(.ambiguousSpace(understood: understood, query: query, candidates: names))
        }
    }

    private func ensureShaarConnected() async -> ShaarVoiceCommandError? {
        if await transport.ensureConnected() {
            return nil
        }

        guard isShaarInstalled() else {
            return .shaarNotInstalled
        }

        if !isShaarRunning() {
            logger.notice("Shaar not running — launching Shaar for voice command")
            let launched = await launchShaar()
            guard launched else {
                return .shaarLaunchFailed
            }
        }

        for delay in connectRetryDelays {
            await sleep(delay)
            if await transport.ensureConnected() {
                return nil
            }
        }

        return .shaarUnavailable
    }

    private static func defaultLaunchShaar() async -> Bool {
        guard let appURL = ShaarInstallation.applicationURL() else {
            return false
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        do {
            _ = try await NSWorkspace.shared.openApplication(at: appURL, configuration: configuration)
            return true
        } catch {
            return false
        }
    }
}
