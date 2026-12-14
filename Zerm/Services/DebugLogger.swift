import Foundation

/// App-owned rolling debug log for field diagnostics. Unified logging drops
/// .debug/.info messages by default and OSLogStore is unreliable on user
/// machines, so when the user enables debug logging we append to a plain-text
/// file they can send us. Never call from the real-time audio callback.
final class DebugLogger: @unchecked Sendable {
    static let shared = DebugLogger()

    static let defaultsKey = "DebugLoggingEnabled"
    private static let maxLogFileBytes: UInt64 = 5 * 1024 * 1024

    let logsDirectory: URL
    let logFileURL: URL

    private let queue = DispatchQueue(label: "com.arcusis.zerm.debuglogger", qos: .utility)
    private let enabledLock = NSLock()
    private var _isEnabled: Bool

    // Accessed on `queue` only
    private var fileHandle: FileHandle?
    private var fileBytes: UInt64 = 0
    private var didWriteBanner = false
    private let timestampFormatter: DateFormatter

    var isEnabled: Bool {
        enabledLock.lock()
        defer { enabledLock.unlock() }
        return _isEnabled
    }

    private init() {
        let appSupportDirectory = AppStoragePaths.root
        logsDirectory = appSupportDirectory.appendingPathComponent("Logs")
        logFileURL = logsDirectory.appendingPathComponent("zerm-debug.log")

        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        timestampFormatter = formatter

        _isEnabled = UserDefaults.standard.bool(forKey: Self.defaultsKey)

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(defaultsChanged),
            name: UserDefaults.didChangeNotification,
            object: nil
        )
    }

    func log(_ category: String, _ message: @autoclosure () -> String) {
        guard isEnabled else { return }
        let line = message()
        queue.async { [self] in
            append(category: category, message: line)
        }
    }

    @objc private func defaultsChanged() {
        let newValue = UserDefaults.standard.bool(forKey: Self.defaultsKey)
        enabledLock.lock()
        let changed = _isEnabled != newValue
        _isEnabled = newValue
        enabledLock.unlock()
        if changed {
            queue.async { [self] in
                append(category: "DebugLogger", message: "debug logging \(newValue ? "enabled" : "disabled")")
            }
        }
    }

    // MARK: - File writing (on `queue` only)

    private func append(category: String, message: String) {
        if !didWriteBanner {
            didWriteBanner = true
            let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
            let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
            writeLine(
                category: "DebugLogger",
                message:
                    "=== Zerem \(version) (\(build)) — macOS \(ProcessInfo.processInfo.operatingSystemVersionString) ==="
            )
        }
        writeLine(category: category, message: message)
    }

    private func writeLine(category: String, message: String) {
        guard let handle = openFileIfNeeded() else { return }
        // Redacted on the way in: the user sends this file as it is.
        let line = "\(timestampFormatter.string(from: Date())) [\(category)] \(DiagnosticRedactor.redact(message))\n"
        guard let data = line.data(using: .utf8) else { return }
        do {
            try handle.write(contentsOf: data)
            fileBytes += UInt64(data.count)
            if fileBytes > Self.maxLogFileBytes {
                rotate()
            }
        } catch {
            fileHandle = nil
        }
    }

    private func openFileIfNeeded() -> FileHandle? {
        if let fileHandle { return fileHandle }
        do {
            let handle = try Self.openOwnerOnly(logFileURL)
            fileBytes = try handle.seekToEnd()
            fileHandle = handle
            return handle
        } catch {
            return nil
        }
    }

    /// Opens the log for writing, keeping it and its folder readable by the owner alone,
    /// including files an earlier version created.
    static func openOwnerOnly(_ fileURL: URL) throws -> FileHandle {
        let fileManager = FileManager.default
        let directory = fileURL.deletingLastPathComponent()
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        try fileManager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        if !fileManager.fileExists(atPath: fileURL.path) {
            fileManager.createFile(atPath: fileURL.path, contents: nil, attributes: [.posixPermissions: 0o600])
        }
        try fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
        return try FileHandle(forWritingTo: fileURL)
    }

    private func rotate() {
        try? fileHandle?.close()
        fileHandle = nil
        let previousURL = logsDirectory.appendingPathComponent("zerm-debug.old.log")
        try? FileManager.default.removeItem(at: previousURL)
        try? FileManager.default.moveItem(at: logFileURL, to: previousURL)
        fileBytes = 0
    }
}
