import Combine
import Foundation

@MainActor
final class WhisperModelWarmupCoordinator: ObservableObject {
    static let shared = WhisperModelWarmupCoordinator()

    @Published private(set) var warmingModels: Set<String> = []

    private init() {}

    func isWarming(modelNamed name: String) -> Bool {
        warmingModels.contains(name)
    }

    func scheduleWarmup(for model: WhisperModel, whisperModelManager: WhisperModelManager) {
        guard shouldWarmup(modelName: model.name),
            !warmingModels.contains(model.name)
        else {
            return
        }

        warmingModels.insert(model.name)

        Task {
            do {
                try await runWarmup(for: model, whisperModelManager: whisperModelManager)
            } catch {
                await MainActor.run {
                    whisperModelManager.logger.error(
                        "❌ Warmup failed for \(model.name, privacy: .public): \(error.localizedDescription, privacy: .public)"
                    )
                }
            }

            await MainActor.run {
                _ = self.warmingModels.remove(model.name)
            }
        }
    }

    private func runWarmup(for model: WhisperModel, whisperModelManager: WhisperModelManager) async throws {
        guard let sampleURL = warmupSampleURL() else { return }
        // No model provider: warm up on a temporary context so the resident model stays loaded.
        let service = WhisperTranscriptionService(modelsDirectory: whisperModelManager.modelsDirectory)
        _ = try await service.transcribe(audioURL: sampleURL, model: model)
    }

    private func warmupSampleURL() -> URL? {
        let bundle = Bundle.main
        let candidates: [URL?] = [
            bundle.url(forResource: "esc", withExtension: "wav", subdirectory: "Resources/Sounds"),
            bundle.url(forResource: "esc", withExtension: "wav", subdirectory: "Sounds"),
            bundle.url(forResource: "esc", withExtension: "wav"),
        ]

        for candidate in candidates {
            if let url = candidate {
                return url
            }
        }

        return nil
    }

    private func shouldWarmup(modelName: String) -> Bool {
        !modelName.contains("q5") && !modelName.contains("q8")
    }
}
