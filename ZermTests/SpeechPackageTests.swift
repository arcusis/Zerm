import FluidAudio
import Foundation
import Testing

@testable import Zerm

struct SpeechPackageTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["ZERM_WHISPER_PRESSURE"] != nil))
    func repeatedBilingualTranscription() async throws {
        let env = ProcessInfo.processInfo.environment
        let root = URL(fileURLWithPath: try #require(env["ZERM_WHISPER_PRESSURE"]))
        let path = try #require(env["ZERM_WHISPER_MODEL"])
        let hash = try #require(ModelIntegrity.whisperSHA256["ggml-large-v3-turbo-q5_0"])
        try #require(ModelIntegrity.verify(fileURL: URL(fileURLWithPath: path), expectedSHA256: hash))
        let engine = try await WhisperContext.createContext(path: path)
        do {
            for _ in 0..<6 {
                for (file, language, word) in [("jfk.wav", "en", "country"), ("he.aiff", "he", "שלום")] {
                    let samples = try await AudioProcessor().processAudioToSamples(root.appendingPathComponent(file))
                    let success = await engine.fullTranscribe(
                        samples: samples, forceDisableVAD: true, languageCode: language)
                    let text = await engine.getTranscription()
                    #expect(success)
                    #expect(text.lowercased().contains(word))
                }
            }
        } catch {
            await engine.releaseResources()
            throw error
        }
        await engine.releaseResources()
    }

    @Test func interruptedReadDoesNotReturnPrefixHash() {
        var reads = 0
        let digest = ModelIntegrity.sha256 {
            reads += 1
            guard reads == 1 else { throw CocoaError(.fileReadUnknown) }
            return Data("prefix".utf8)
        }
        #expect(reads == 2)
        #expect(digest == nil)
    }

    @Test func changedWeightsOfSameSizeInvalidateVerification() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("weights")
        try Data([1, 2]).write(to: file)
        let hash = try #require(ModelIntegrity.sha256(ofFileAt: file))
        let package = SpeechModelPackage(name: "fixture", source: "", files: [("weights", hash, 2)])
        try await package.verifyForInference(at: root)
        try Data([2, 1]).write(to: file, options: .atomic)
        #expect(package.installed(at: root))
        await #expect(throws: ZermEngineError.self) { try await package.verifyForInference(at: root) }
        try Data([1, 2]).write(to: file)
        try await package.verifyForInference(at: root)
    }

    @Test func readFailureIsNotAnEmptyFile() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        #expect(ModelIntegrity.sha256(ofFileAt: directory) == nil)
    }

    @Test func packageFilesArePinned() {
        for (name, package) in SpeechModelPackage.packages {
            #expect(package.name == name)
            #expect(!package.files.isEmpty)
            #expect(Set(package.files.map(\.path)).count == package.files.count)
            for file in package.files {
                #expect(file.digest.count == 64 && file.digest.allSatisfy(\.isHexDigit))
                #expect(file.size > 0)
                #expect(!file.path.contains("..") && !file.path.hasPrefix("/"))
            }
        }
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["ZERM_SPEECH_DOWNLOAD"] == "1"))
    func installHebrewPackage() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let package = try #require(SpeechModelPackage.packages["zipformer-he"])
        let directory = root.appendingPathComponent(package.name)
        try await package.download(to: directory) { _ in }
        #expect(package.installed(at: directory))
    }

    // Opt in with fixtures/<package name>, jfk.wav and he.aiff under ZERM_SPEECH_FIXTURES.
    @Test(
        .serialized, .enabled(if: ProcessInfo.processInfo.environment["ZERM_SPEECH_FIXTURES"] != nil),
        arguments: SpeechModelPackage.packages.keys.sorted())
    @MainActor func inference(name: String) async throws {
        let root = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["ZERM_SPEECH_FIXTURES"]))
        let directory = root.appendingPathComponent("fixtures").appendingPathComponent(name)
        let package = try #require(SpeechModelPackage.packages[name])
        try #require(package.installed(at: directory))
        let text: String
        if name == "zipformer-he" {
            let model = try #require(TranscriptionModelRegistry.models.first { $0.name == name })
            let service = SherpaOnnxTranscriptionService(modelDirectoryOverride: directory)
            text = try await service.transcribe(audioURL: root.appendingPathComponent("he.aiff"), model: model)
            #expect(text.contains("שלום") && text.contains("עברית"))
        } else {
            let samples = try await AudioProcessor().processAudioToSamples(root.appendingPathComponent("jfk.wav"))
            if name == "phonon-2.5" {
                let models = try AsrModels.loadLocal(from: directory, version: .phonon25)
                let manager = AsrManager(config: .default)
                try await manager.loadModels(models)
                var state = TdtDecoderState.make(decoderLayers: await manager.decoderLayerCount)
                text = try await manager.transcribe(samples, decoderState: &state).text
                await manager.cleanup()
            } else {
                text = try await FluidAudioTranscriptionService.cohere(samples, name: name, directory: directory)
            }
            #expect(text.lowercased().contains("country"))
        }
        print("Fixture \(name) — \(text)")
    }
}
