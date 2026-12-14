import FluidAudio
import Foundation
import KeyboardShortcuts
import Testing
import zlib

@testable import Zerm

/// Behaviour that a dependency upgrade can change without breaking the build.
@MainActor
struct DependencyCompatibilityTests {
    /// The stored and exported shortcut format must survive a KeyboardShortcuts upgrade.
    @Test func shortcutsSavedByEarlierReleasesDecode() throws {
        let saved = Data(#"{"carbonKeyCode":15,"carbonModifiers":6144}"#.utf8)
        let shortcut = try JSONDecoder().decode(KeyboardShortcuts.Shortcut.self, from: saved)
        #expect(shortcut == KeyboardShortcuts.Shortcut(.r, modifiers: [.control, .option]))
    }

    @Test func readAloudKeepsItsInitialShortcut() {
        #expect(
            KeyboardShortcuts.Name.readSelectedTextAloud.initialShortcut
                == KeyboardShortcuts.Shortcut(.r, modifiers: [.control, .option]))
    }

    /// FluidAudio 0.18 keeps overlapping speech by default; a transcript line has one speaker.
    @Test(arguments: [SpeakerCount.automatic, .fixed(3)])
    func diarizationProducesNonOverlappingTurns(speakers: SpeakerCount) {
        #expect(FileDiarizer.configuration(for: speakers).exclusiveSegments)
    }
}

/// The Core ML encoder is the only archive the app unpacks, and the app is not sandboxed.
struct CoreMLEncoderArchiveTests {
    private static let root = "ggml-tiny-encoder.mlmodelc"
    private let directory: URL

    init() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("coreml-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    private static func encoder(root: String = root, marker: String = "new") -> [StoredZip.Entry] {
        [.directory("\(root)/"), .directory("\(root)/weights/")]
            + CoreMLEncoderArchive.requiredFiles.map { .file("\(root)/\($0)", marker) }
    }

    @discardableResult
    private func install(
        _ entries: [StoredZip.Entry],
        modelName: String = "ggml-tiny",
        limits: CoreMLEncoderArchive.Limits = .init()
    ) async throws -> URL {
        let zip = directory.appendingPathComponent("encoder.zip")
        try StoredZip.data(entries).write(to: zip)
        defer { try? FileManager.default.removeItem(at: zip) }
        return try await CoreMLEncoderArchive.install(zipAt: zip, modelName: modelName, into: directory, limits: limits)
    }

    private func contents() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: directory.path).sorted()
    }

    @Test func installsOnlyTheEncoderTree() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let installed = try await install(Self.encoder() + [.file("__MACOSX/\(Self.root)/._model.mil", "finder")])

        #expect(installed.lastPathComponent == Self.root)
        #expect(
            try String(contentsOf: installed.appendingPathComponent("weights/weight.bin"), encoding: .utf8) == "new")
        #expect(try contents() == [Self.root])
    }

    @Test func installsThePinnedLargeV2LayoutUnderTheModelName() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let installed = try await install(Self.encoder(root: "ggml-large-encoder.mlmodelc"), modelName: "ggml-large-v2")

        #expect(installed.lastPathComponent == "ggml-large-v2-encoder.mlmodelc")
    }

    @Test(arguments: [
        StoredZip.Entry.file("\(root)/../escaped", "x"),
        .file("/tmp/escaped", "x"),
        .file("elsewhere/file", "x"),
        .file("\(root)\\..\\escaped", "x"),
        .file("\(root)/model.mil", "duplicate"),
        .symlink("\(root)/link", to: "/tmp"),
    ])
    func refusesAndKeepsTheInstalledEncoder(entry: StoredZip.Entry) async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let installed = try await install(Self.encoder(marker: "old"))

        await #expect(throws: CoreMLEncoderArchive.Failure.unexpectedEntry) {
            try await install(Self.encoder() + [entry])
        }
        #expect(try String(contentsOf: installed.appendingPathComponent("model.mil"), encoding: .utf8) == "old")
        #expect(try contents() == [Self.root])
    }

    @Test func boundsTheOutput() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        await #expect(throws: CoreMLEncoderArchive.Failure.tooLarge) {
            try await install(Self.encoder(), limits: .init(byteCount: 4))
        }
        await #expect(throws: CoreMLEncoderArchive.Failure.tooLarge) {
            try await install(Self.encoder(), limits: .init(entryCount: 2))
        }
        // An entry that holds more than it declares.
        await #expect(throws: CoreMLEncoderArchive.Failure.tooLarge) {
            try await install(Self.encoder() + [.file("\(Self.root)/extra", "much longer", declaredSize: 1)])
        }
        #expect(try contents().isEmpty)
    }

    @Test func anIncompleteEncoderDoesNotReplaceACompleteOne() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        try await install(Self.encoder(marker: "old"))

        await #expect(throws: CoreMLEncoderArchive.Failure.incomplete) {
            try await install([.file("\(Self.root)/model.mil", "new")])
        }
        let replaced = try await install(Self.encoder(marker: "newer"))
        #expect(try String(contentsOf: replaced.appendingPathComponent("model.mil"), encoding: .utf8) == "newer")
        #expect(try contents() == [Self.root])
    }

    @Test @MainActor func everyCatalogEncoderHasAPublishedChecksum() {
        let names = TranscriptionModelRegistry.models
            .filter { $0.provider == .whisper }
            .map(\.name)
            .filter { WhisperModelFile.hasCoreMLEncoder(modelName: $0) }
        #expect(!names.isEmpty)
        for name in names {
            #expect(ModelIntegrity.whisperCoreMLSHA256[name] != nil, "\(name)")
        }
    }
}

/// Writes uncompressed zips, including names and file types that ordinary tools refuse to create.
struct StoredZip {
    struct Entry: Sendable {
        let name: String
        let body: Data
        let mode: UInt32
        let declaredSize: Int

        static func file(_ name: String, _ text: String, declaredSize: Int? = nil) -> Entry {
            Entry(name: name, body: Data(text.utf8), mode: 0o100644, declaredSize: declaredSize ?? text.utf8.count)
        }

        static func directory(_ name: String) -> Entry {
            Entry(name: name, body: Data(), mode: 0o040755, declaredSize: 0)
        }

        static func symlink(_ name: String, to target: String) -> Entry {
            Entry(name: name, body: Data(target.utf8), mode: 0o120777, declaredSize: target.utf8.count)
        }
    }

    static func data(_ entries: [Entry]) -> Data {
        var local = Data()
        var central = Data()
        for entry in entries {
            let name = Data(entry.name.utf8)
            let crc = entry.body.withUnsafeBytes {
                UInt32(crc32(0, $0.bindMemory(to: Bytef.self).baseAddress, uInt($0.count)))
            }
            let offset = local.count
            // Version needed, flags, method, time, date, CRC, sizes, name and extra lengths.
            var header = Data()
            header.append(words: 20, 0, 0, 0, 0)
            header.append(longs: crc, UInt32(entry.body.count), UInt32(entry.declaredSize))
            header.append(words: UInt16(name.count), 0)

            local.append(longs: 0x0403_4b50)
            local += header + name + entry.body

            central.append(longs: 0x0201_4b50)
            central.append(words: 0x0314)  // Made on Unix, so the mode below applies.
            central += header
            central.append(words: 0, 0, 0)
            central.append(longs: entry.mode << 16, UInt32(offset))
            central += name
        }
        var end = Data()
        end.append(longs: 0x0605_4b50)
        end.append(words: 0, 0, UInt16(entries.count), UInt16(entries.count))
        end.append(longs: UInt32(central.count), UInt32(local.count))
        end.append(words: 0)
        return local + central + end
    }
}

extension Data {
    fileprivate mutating func append(words: UInt16...) {
        for word in words { Swift.withUnsafeBytes(of: word.littleEndian) { append(contentsOf: $0) } }
    }

    fileprivate mutating func append(longs: UInt32...) {
        for long in longs { Swift.withUnsafeBytes(of: long.littleEndian) { append(contentsOf: $0) } }
    }
}
