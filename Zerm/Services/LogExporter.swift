import Foundation
import OSLog

/// Removes what a diagnostic must not carry off the Mac: credentials, home directory paths and
/// audio device names, which often contain the owner's name.
enum DiagnosticRedactor {
    private typealias Rule = (pattern: NSRegularExpression, template: String)

    private static let rules: [Rule] = [
        // Credentials
        rule(#"(?i)\b(bearer|basic)\s+[A-Za-z0-9._~+/=\-]{8,}"#, "$1 <redacted>"),
        rule(
            #"(?i)\b((?:x[_-])?(?:xi[_-])?api[_-]?key|access[_-]?token|refresh[_-]?token|client[_-]?secret|license[_-]?key|authorization|token|secret|password)(["']?\s*[:=]\s*["']?)(?!(?:bearer|basic)\s)[^\s"',&}<]+"#,
            "$1$2<redacted>"),
        rule(#"([?&]key=)[^&\s"']+"#, "$1<redacted>"),
        rule(#"\b(?:sk|gsk|rk|pk|xai)[-_][A-Za-z0-9_*\-]{12,}"#, "<redacted>"),
        rule(#"\bAIza[0-9A-Za-z_\-]{20,}"#, "<redacted>"),
        rule(#"\beyJ[A-Za-z0-9_\-]+\.[A-Za-z0-9_\-]+\.[A-Za-z0-9_\-]+"#, "<redacted>"),
        rule(#"(://)[^/\s:@]+:[^/\s@]+@"#, "$1<redacted>@"),
        // Home directories of any account
        rule(#"/Users/(?!Shared\b)[^/\s"':,)]+"#, "~"),
        // The formats in which the app logs audio devices, connected or not
        rule(#"(\bname=).*?(,? uid=)[^\n]*?(?=,? transport=|$)"#, "$1<device>$2<device>"),
        rule(#"(\bdevice=\d+ name=).*?(?= dur=|$)"#, "$1<device>"),
        rule(#"(\bdevice=\d+ \().*?(\) mode=)"#, "$1<device>$2"),
        rule(#"(\bswitched to \d+ \().*?(\), fmt=)"#, "$1<device>$2"),
        rule(
            #"((?:Auto-selecting new device|No built-in device found, using|Selected prioritized device): ).*$"#,
            "$1<device>"),
        rule(#"(Saved device UID ).*?( is no longer available)"#, "$1<device>$2"),
    ]

    private static func rule(_ pattern: String, _ template: String) -> Rule {
        // The patterns are literals covered by tests, so a failure here is a programming error.
        (try! NSRegularExpression(pattern: pattern, options: .anchorsMatchLines), template)
    }

    static func redact(
        _ text: String,
        deviceNames: [String] = [],
        homeDirectory: String = NSHomeDirectory()
    ) -> String {
        // The exact home directory first: it may contain spaces or live outside /Users.
        var result = homeDirectory.count > 1 ? text.replacingOccurrences(of: homeDirectory, with: "~") : text

        for rule in rules {
            result = rule.pattern.stringByReplacingMatches(
                in: result,
                range: NSRange(result.startIndex..., in: result),
                withTemplate: rule.template
            )
        }

        // Longest first, so a name that contains a shorter one is removed whole.
        for name in deviceNames.filter({ $0.count > 2 }).sorted(by: { $0.count > $1.count }) {
            result = result.replacingOccurrences(of: name, with: "<device>")
        }
        return result
    }
}

final class LogExporter {
    static let shared = LogExporter()

    private let logger = Logger(subsystem: "com.arcusis.zerm", category: "LogExporter")
    private let subsystem = "com.arcusis.zerm"
    private let maxSessionsToKeep = 3
    private let sessionsKey = "logExporter.sessionStartDates.v1"

    private(set) var sessionStartDates: [Date] = []

    private init() {
        var loadedDates: [Date] = []
        if let data = UserDefaults.standard.data(forKey: sessionsKey),
            let dates = try? JSONDecoder().decode([Date].self, from: data)
        {
            loadedDates = dates
        }

        sessionStartDates = [Date()] + loadedDates
        sessionStartDates = Array(sessionStartDates.prefix(maxSessionsToKeep))
        saveSessions()

        logger.notice("🎙️ LogExporter initialized, \(self.sessionStartDates.count, privacy: .public) session(s) tracked")
    }

    private func saveSessions() {
        if let data = try? JSONEncoder().encode(sessionStartDates) {
            UserDefaults.standard.set(data, forKey: sessionsKey)
        }
    }

    func exportLogs() async throws -> URL {
        logger.notice("🎙️ Starting log export")

        let logs = try await fetchLogs()
        let fileURL = try saveLogsToFile(logs)

        logger.notice("🎙️ Log export completed")
        return fileURL
    }

    private func fetchLogs() async throws -> [String] {
        let (systemInfo, deviceNames) = await MainActor.run {
            let audio = AudioDeviceManager.shared
            let names =
                audio.availableDevices.flatMap { [$0.name, $0.uid] }
                + audio.prioritizedDevices.flatMap { [$0.name, $0.id] }
            return (SystemInfoService.shared.getSystemInfoString(), names)
        }

        let store = try OSLogStore(scope: .system)
        let predicate = NSPredicate(format: "subsystem == %@", subsystem)

        var logLines: [String] = []
        let dateFormatter = DateFormatter()
        dateFormatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"

        logLines.append("=== Zerem Diagnostic Logs ===")
        logLines.append("Export Date: \(dateFormatter.string(from: Date()))")
        logLines.append("Subsystem: \(subsystem)")
        logLines.append("Total Sessions: \(sessionStartDates.count)")
        logLines.append("================================")
        logLines.append("")
        logLines.append(systemInfo)
        logLines.append("")

        // Build session ranges with labels
        let totalSessions = sessionStartDates.count
        var sessionRanges: [(label: String, start: Date, end: Date?)] = []

        for i in 0..<totalSessions {
            let start = sessionStartDates[i]
            let end: Date? = (i == 0) ? nil : sessionStartDates[i - 1]
            let sessionNumber = totalSessions - i

            let label: String
            if totalSessions == 1 {
                label = "Session 1 (Current)"
            } else if i == 0 {
                label = "Session \(sessionNumber) (Current)"
            } else if i == totalSessions - 1 {
                label = "Session 1 (Oldest)"
            } else {
                label = "Session \(sessionNumber)"
            }

            sessionRanges.append((label, start, end))
        }

        // Fetch logs for each session (oldest first for chronological order)
        for (label, startDate, endDate) in sessionRanges.reversed() {
            logLines.append("--- \(label) ---")
            logLines.append("")

            let position = store.position(date: startDate)
            let entries = try store.getEntries(at: position, matching: predicate)

            var sessionLogCount = 0
            for entry in entries {
                guard let logEntry = entry as? OSLogEntryLog else { continue }

                if let endDate, logEntry.date >= endDate { break }

                let timestamp = dateFormatter.string(from: logEntry.date)
                let level = logLevelString(logEntry.level)
                let category = logEntry.category
                let message = DiagnosticRedactor.redact(logEntry.composedMessage, deviceNames: deviceNames)

                logLines.append("[\(timestamp)] [\(level)] [\(category)] \(message)")
                sessionLogCount += 1
            }

            if sessionLogCount == 0 {
                logLines.append("No logs found for this session.")
            }

            logLines.append("")
        }

        return logLines
    }

    private func logLevelString(_ level: OSLogEntryLog.Level) -> String {
        switch level {
        case .undefined: return "UNDEFINED"
        case .debug: return "DEBUG"
        case .info: return "INFO"
        case .notice: return "NOTICE"
        case .error: return "ERROR"
        case .fault: return "FAULT"
        @unknown default: return "UNKNOWN"
        }
    }

    private func saveLogsToFile(_ logs: [String]) throws -> URL {
        let dateFormatter = DateFormatter()
        dateFormatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        let timestamp = dateFormatter.string(from: Date())
        guard let downloadsURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first else {
            throw NSError(
                domain: "LogExporter", code: 1,
                userInfo: [NSLocalizedDescriptionKey: String(localized: "Downloads directory unavailable")])
        }

        return try Self.writeExport(logs.joined(separator: "\n"), named: "Zerm_Logs_\(timestamp)", in: downloadsURL)
    }

    /// Creates an owner-only file and never replaces one: a taken name gets a numeric suffix.
    static func writeExport(_ content: String, named baseName: String, in directory: URL) throws -> URL {
        for attempt in 1...100 {
            let suffix = attempt == 1 ? "" : "-\(attempt)"
            let fileURL = directory.appendingPathComponent("\(baseName)\(suffix).log")
            // O_EXCL also refuses to follow a symbolic link planted at the destination.
            let descriptor = open(fileURL.path, O_WRONLY | O_CREAT | O_EXCL, mode_t(0o600))
            guard descriptor >= 0 else {
                if errno == EEXIST { continue }
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
            let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
            try handle.write(contentsOf: Data(content.utf8))
            try handle.close()
            return fileURL
        }
        throw POSIXError(.EEXIST)
    }
}
