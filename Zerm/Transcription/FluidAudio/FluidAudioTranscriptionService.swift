import AVFoundation
import CoreML
import FluidAudio
import Foundation
import os.log

class FluidAudioTranscriptionService: TranscriptionService {
    private var asrManager: AsrManager?
    private var vadManager: VadManager?
    private var activeVersion: AsrModelVersion?
    private var cachedModels: AsrModels?
    private var loadingTask: (version: AsrModelVersion, task: Task<AsrModels, Error>)?
    private let logger = Logger(subsystem: "com.arcusis.zerm.fluidaudio", category: "FluidAudioTranscriptionService")

    private func version(for model: any TranscriptionModel) -> AsrModelVersion {
        FluidAudioModelManager.asrVersion(for: model.name)
    }

    private func ensureModelsLoaded(for version: AsrModelVersion) async throws {
        if asrManager != nil, activeVersion == version {
            return
        }

        // Clean up existing manager but preserve cachedModels for reuse
        await asrManager?.cleanup()
        asrManager = nil
        vadManager = nil
        activeVersion = nil

        let models = try await getOrLoadModels(for: version)

        let manager = AsrManager(config: .default)
        try await manager.loadModels(models)
        self.asrManager = manager
        self.activeVersion = version
    }

    // Returns cached models or loads from disk; deduplicates concurrent loads
    func getOrLoadModels(for version: AsrModelVersion) async throws -> AsrModels {
        if let cached = cachedModels, cached.version == version {
            return cached
        }

        // Deduplicate concurrent loads for the same version
        if let (existingVersion, existingTask) = loadingTask, existingVersion == version {
            return try await existingTask.value
        }

        let task = Task {
            if version == .phonon25, let package = SpeechModelPackage.packages["phonon-2.5"] {
                try await package.verifyForInference(at: package.directory)
                return try AsrModels.loadLocal(from: package.directory, version: version)
            }
            return try await AsrModels.loadFromCache(
                configuration: nil,
                version: version
            )
        }
        loadingTask = (version, task)

        do {
            let models = try await task.value
            self.cachedModels = models
            // Only clear if we're still the current loading task
            if loadingTask?.version == version {
                self.loadingTask = nil
            }
            return models
        } catch {
            // Only clear if we're still the current loading task
            if loadingTask?.version == version {
                self.loadingTask = nil
            }
            if error is CancellationError { throw error }
            // A pre-2.8.6 V3 cache loads once FluidAudio fetches the file it added. If that fetch
            // failed (offline), say what is needed instead of a generic load failure.
            if version == .v3, FluidAudioModelManager.cacheState(forModelNamed: "parakeet-tdt-0.6b-v3") == .needsUpdate
            {
                logger.error("❌ Parakeet update download failed: \(error.localizedDescription, privacy: .public)")
                throw FluidAudioModelError.updateDownloadRequired
            }
            // Missing or partially migrated model files (#173) must reach the user as a load
            // failure with a re-download hint, not as an opaque CoreML error or a silent fallback.
            logger.error("❌ Parakeet model load failed: \(error.localizedDescription, privacy: .public)")
            throw ZermEngineError.modelLoadFailed
        }
    }

    func loadModel(for model: FluidAudioModel) async throws {
        // Parakeet Unified has its own service; don't warm TDT v3 through the version fallback.
        guard FluidAudioModelManager.modelVersionMap[model.name] != nil else { return }
        try await ensureModelsLoaded(for: version(for: model))
    }

    func transcribe(audioURL: URL, model: any TranscriptionModel) async throws -> String {
        let audioSamples = try await AudioProcessor().processAudioToSamples(audioURL)
        return try await transcribe(samples: audioSamples, model: model)
    }

    /// Transcribes 16 kHz mono samples. Streaming commits through here so its final text is the
    /// same as a batch run over the recording.
    func transcribe(samples audioSamples: [Float], model: any TranscriptionModel) async throws -> String {
        if model.name.hasPrefix("cohere-"), let package = SpeechModelPackage.packages[model.name] {
            return try await Self.cohere(audioSamples, name: model.name, directory: package.directory)
        }
        let targetVersion = version(for: model)
        try await ensureModelsLoaded(for: targetVersion)

        guard let asrManager = asrManager else {
            throw ASRError.notInitialized
        }

        let isVADEnabled = UserDefaults.standard.bool(forKey: "IsVADEnabled")

        // Silence is cut at every length: on a fixed corpus of short clips, pauses and pure
        // silence this changed no word and ran faster (#353). When VAD finds no speech the full
        // audio is still transcribed, so a missed quiet phrase is never dropped.
        var speechAudio = audioSamples
        if isVADEnabled {
            if let vadManager = await loadedVADManager() {
                do {
                    let segments = try await vadManager.segmentSpeechAudio(audioSamples)
                    speechAudio = segments.isEmpty ? audioSamples : segments.flatMap { $0 }
                } catch {
                    logger.notice(
                        "VAD segmentation failed; using full audio: \(error.localizedDescription, privacy: .public)")
                    speechAudio = audioSamples
                }
            }
        }

        // Pad with 1s of silence to capture final punctuation at sequence boundary
        let trailingSilenceSamples = 16_000
        let maxSingleChunkSamples = 240_000
        if speechAudio.count + trailingSilenceSamples <= maxSingleChunkSamples {
            speechAudio += [Float](repeating: 0, count: trailingSilenceSamples)
        }

        do {
            var decoderState = TdtDecoderState.make(decoderLayers: await asrManager.decoderLayerCount)
            let result = try await asrManager.transcribe(speechAudio, decoderState: &decoderState)
            return result.text
        } catch {
            // CoreML model handles can go stale after the app sits idle and memory is paged
            // out, surfacing as "Unable to compute asynchronous prediction using ML Program".
            // The manager still reports as loaded, so a plain retry reuses the broken handles —
            // reload the models from disk and re-create the manager once, then retry. (VoiceInk #614)
            logger.notice(
                "ASR prediction failed; reloading models and retrying once: \(error.localizedDescription, privacy: .public)"
            )
            try await reloadModels(for: targetVersion)
            guard let reloadedManager = self.asrManager else { throw error }
            var retryDecoderState = TdtDecoderState.make(decoderLayers: await reloadedManager.decoderLayerCount)
            let result = try await reloadedManager.transcribe(speechAudio, decoderState: &retryDecoderState)
            return result.text
        }
    }

    static func cohere(_ audio: [Float], name: String, directory: URL) async throws -> String {
        guard let package = SpeechModelPackage.packages[name] else { throw ZermEngineError.modelLoadFailed }
        try await package.verifyForInference(at: directory)
        let variant: CohereAsrConfig.Model = name == "cohere-nano" ? .transcribe2Nano : .transcribe2
        let models = try await CoherePipeline.loadModels(
            encoderDir: directory, decoderDir: directory, vocabDir: directory,
            model: variant, wordTimestamps: false
        )
        try Task.checkCancellation()
        let transcript = try await CoherePipeline().transcribeLong(audio: audio, models: models, language: nil)
        return transcript.text
    }

    private func loadedVADManager() async -> VadManager? {
        if let vadManager { return vadManager }
        do {
            vadManager = try await VadManager(config: VadConfig(defaultThreshold: 0.7))
        } catch {
            logger.notice(
                "VAD init failed; falling back to full audio: \(error.localizedDescription, privacy: .public)")
        }
        return vadManager
    }

    /// Forces a fresh model reload from disk, discarding cached (possibly stale) CoreML handles. (VoiceInk #614)
    private func reloadModels(for version: AsrModelVersion) async throws {
        await asrManager?.cleanup()
        asrManager = nil
        vadManager = nil
        activeVersion = nil
        cachedModels = nil
        loadingTask = nil
        try await ensureModelsLoaded(for: version)
    }

    // Releases ASR/VAD resources but preserves cached models for reuse
    func cleanup() async {
        if let manager = asrManager {
            await manager.cleanup()
        }
        asrManager = nil
        vadManager = nil
        activeVersion = nil
    }

}
