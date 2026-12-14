import Foundation

final class SherpaOnnxTranscriptionService: TranscriptionService {
    private let modelsRoot: URL
    private let modelDirectoryOverride: URL?

    init(
        modelsRoot: URL = AppStoragePaths.root.appendingPathComponent("SherpaOnnxModels", isDirectory: true),
        modelDirectoryOverride: URL? = nil
    ) {
        self.modelsRoot = modelsRoot
        self.modelDirectoryOverride = modelDirectoryOverride
    }

    func transcribe(audioURL: URL, model: any TranscriptionModel) async throws -> String {
        try Task.checkCancellation()
        guard let model = model as? SherpaOnnxModel, model.provider == .sherpaOnnx else {
            throw ZermEngineError.modelLoadFailed
        }

        let directory = modelDirectoryOverride ?? SherpaOnnxModelManager.modelDirectory(for: model, under: modelsRoot)
        if let package = SpeechModelPackage.packages[model.name] {
            try await package.verifyForInference(at: directory)
        }
        let files = SherpaOnnxRecognizerConfiguration.files(for: model, in: directory)
        guard files.requiredFiles.allSatisfy({ FileManager.default.fileExists(atPath: $0.path) }) else {
            throw ZermEngineError.modelLoadFailed
        }

        let samples = try await AudioProcessor().processAudioToSamples(audioURL)
        try Task.checkCancellation()
        guard !samples.isEmpty else { throw ZermEngineError.transcriptionFailed }

        if model.family == .hebrewZipformer {
            return try Self.decodeHebrew(samples, files: files)
        }

        var config = try SherpaOnnxRecognizerConfiguration.makeConfig(for: model, in: directory)
        let recognizer = withUnsafePointer(to: &config) {
            SherpaOnnxOfflineRecognizer(config: $0)
        }
        let result = recognizer.decode(samples: samples, sampleRate: 16_000)
        try Task.checkCancellation()
        return result.text
    }

    private static func decodeHebrew(_ samples: [Float], files: SherpaOnnxRecognizerFiles) throws -> String {
        guard let decoder = files.decoder, let joiner = files.joiner else { throw ZermEngineError.modelLoadFailed }
        let transducer = sherpaOnnxOnlineTransducerModelConfig(
            encoder: files.encoder.path, decoder: decoder.path, joiner: joiner.path
        )
        var config = sherpaOnnxOnlineRecognizerConfig(
            featConfig: sherpaOnnxFeatureConfig(),
            modelConfig: sherpaOnnxOnlineModelConfig(
                tokens: files.tokens.path, transducer: transducer, numThreads: 2, modelType: "zipformer2"
            )
        )
        guard let engine = SherpaOnnxCreateOnlineRecognizer(&config) else { throw ZermEngineError.modelLoadFailed }
        defer { SherpaOnnxDestroyOnlineRecognizer(engine) }
        guard let stream = SherpaOnnxCreateOnlineStream(engine) else { throw ZermEngineError.modelLoadFailed }
        defer { SherpaOnnxDestroyOnlineStream(stream) }
        func drain() throws {
            while SherpaOnnxIsOnlineStreamReady(engine, stream) != 0 {
                try Task.checkCancellation()
                SherpaOnnxDecodeOnlineStream(engine, stream)
            }
        }
        try samples.withUnsafeBufferPointer { buffer in
            for start in stride(from: 0, to: samples.count, by: 16000) {
                let count = min(16000, samples.count - start)
                SherpaOnnxOnlineStreamAcceptWaveform(stream, 16000, buffer.baseAddress! + start, Int32(count))
                try drain()
            }
        }
        // Model export needs 1.5 seconds of silence to emit the final word.
        SherpaOnnxOnlineStreamAcceptWaveform(stream, 16000, [Float](repeating: 0, count: 24000), 24000)
        SherpaOnnxOnlineStreamInputFinished(stream)
        try drain()
        guard let result = SherpaOnnxGetOnlineStreamResult(engine, stream) else {
            throw ZermEngineError.transcriptionFailed
        }
        return SherpaOnnxOnlineRecognitionResult(result: result).text
    }
}
