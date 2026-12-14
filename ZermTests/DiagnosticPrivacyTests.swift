import Foundation
import Testing

@testable import Zerm

/// Synthetic data only: every name, path and key below is invented.
struct DiagnosticPrivacyTests {

    private func redact(_ text: String, deviceNames: [String] = []) -> String {
        DiagnosticRedactor.redact(text, deviceNames: deviceNames, homeDirectory: "/Volumes/Fake Home/tester")
    }

    @Test(arguments: [
        "Authorization: Bearer FAKEtoken1234567890",
        "request failed, api_key=FAKEtoken1234567890",
        #"{"apiKey":"FAKEtoken1234567890"}"#,
        "xi-api-key: FAKEtoken1234567890",
        "GET https://example.invalid/v1?key=FAKEtoken1234567890&alt=json",
        "Incorrect API key provided: sk-proj-FAKEtoken1234567890",
        "license_key=FAKEtoken1234567890",
        "wss://someone:FAKEtoken1234567890@example.invalid/listen",
    ])
    func removesCredentials(line: String) {
        let result = redact(line)
        #expect(!result.contains("FAKEtoken1234567890"), "\(result)")
        #expect(result.contains("<redacted>"), "\(result)")
    }

    @Test func removesHomeDirectories() {
        #expect(redact("open /Volumes/Fake Home/tester/Library/a.wav") == "open ~/Library/a.wav")
        #expect(redact("file:///Users/jane.example/Downloads/a.log") == "file://~/Downloads/a.log")
        #expect(redact("path=/Users/Shared/models/a.bin") == "path=/Users/Shared/models/a.bin")
    }

    @Test(arguments: [
        "🎙️ Device info: name=Jane's AirPods, uid=AA-BB-CC:input",
        "device: id=42 name=Jane's AirPods uid=AA-BB-CC:input transport=Bluetooth manufacturer=Apple",
        "session=a.wav device=42 name=Jane's AirPods dur=1.00s callbacks=3",
        "start requested: device=42 (Jane's AirPods) mode=custom file=a.wav",
        "switchDevice: switched to 42 (Jane's AirPods), fmt=48000Hz/1ch",
        "🎙️ Auto-selecting new device: Jane's AirPods",
        "🎙️ No built-in device found, using: Jane's AirPods",
        "🎙️ Selected prioritized device: Jane's AirPods",
        "🎙️ Saved device UID AA-BB-CC:input is no longer available",
    ])
    func removesDeviceNamesFromKnownLogFormats(line: String) {
        let result = redact(line)
        #expect(!result.contains("Jane"), "\(result)")
        #expect(!result.contains("AA-BB-CC"), "\(result)")
        #expect(result.contains("<device>"), "\(result)")
    }

    @Test func removesConnectedDeviceNamesWhereverTheyAppear() {
        let result = redact("could not open Jane's Studio Mic", deviceNames: ["Jane's Studio Mic"])
        #expect(result == "could not open <device>")
    }

    @Test(arguments: [
        "Blue text prepared: tokens=42 language=he",
        "session=a.wav device=42 dur=2.50s framesIn=120000 peak=-12.0dB",
        "device: id=42 transport=USB manufacturer=Example Audio",
        "transcription failed: The request timed out. status=504",
        "Primary Hotkey: Right Command",
        "License Status: Not Licensed",
    ])
    func keepsUsefulDiagnostics(line: String) {
        #expect(redact(line) == line)
    }

    @Test func exportIsOwnerOnlyAndNeverOverwrites() throws {
        try withTemporaryDirectory { directory in
            let first = try LogExporter.writeExport("first", named: "export", in: directory)
            let second = try LogExporter.writeExport("second", named: "export", in: directory)

            #expect(first.lastPathComponent == "export.log")
            #expect(second.lastPathComponent == "export-2.log")
            #expect(try String(contentsOf: first, encoding: .utf8) == "first")
            #expect(try permissions(of: first) == 0o600)
            #expect(try permissions(of: second) == 0o600)
        }
    }

    @Test func exportDoesNotWriteThroughAPlantedLink() throws {
        try withTemporaryDirectory { directory in
            let target = directory.appendingPathComponent("target.txt")
            try FileManager.default.createSymbolicLink(
                at: directory.appendingPathComponent("export.log"),
                withDestinationURL: target
            )

            let written = try LogExporter.writeExport("content", named: "export", in: directory)

            #expect(written.lastPathComponent == "export-2.log")
            #expect(!FileManager.default.fileExists(atPath: target.path))
        }
    }

    @Test func debugLogIsOwnerOnlyIncludingAnExistingFile() throws {
        try withTemporaryDirectory { directory in
            let logURL = directory.appendingPathComponent("Logs/zerm-debug.log")
            try DebugLogger.openOwnerOnly(logURL).close()
            #expect(try permissions(of: logURL) == 0o600)
            #expect(try permissions(of: logURL.deletingLastPathComponent()) == 0o700)

            try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: logURL.path)
            try DebugLogger.openOwnerOnly(logURL).close()
            #expect(try permissions(of: logURL) == 0o600)
        }
    }

    /// Redaction cannot reach the Mac's unified log, so these files must not emit the values at
    /// all. Read as text: no audio hardware is needed.
    @Test(arguments: [
        "Zerm/CoreAudioRecorder.swift",
        "Zerm/Recorder.swift",
        "Zerm/Services/AudioDeviceManager.swift",
    ])
    func audioLogCallsCarryNoDeviceNameUIDOrFile(path: String) throws {
        let repositoryRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(contentsOf: repositoryRoot.appendingPathComponent(path), encoding: .utf8)
        let logCalls = source.components(separatedBy: .newlines).filter(Self.isLogLine)
        #expect(logCalls.count > 5)

        let sensitive = try Regex(
            #"\\\([^)]*(?:[Nn]ame\b|[Nn]ame\)|UID|[Uu]id\b|\burl\b|URL|\.path\b|lastPathComponent)"#)
        let violations = logCalls.filter { $0.contains(sensitive) }
        #expect(violations.isEmpty, "\(path): \(violations)")
    }

    /// Log calls, plus the lines that build the session summary written to the debug log.
    private static func isLogLine(_ line: String) -> Bool {
        ["logger.", "Logger.", "DebugLogger.shared.log", "dbg(", "return \"device=", "return \"session="]
            .contains { line.contains($0) }
    }

    private func withTemporaryDirectory(_ body: (URL) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("zerm-diagnostics-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try body(directory)
    }

    private func permissions(of url: URL) throws -> Int {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        return try #require(attributes[.posixPermissions] as? Int)
    }
}
