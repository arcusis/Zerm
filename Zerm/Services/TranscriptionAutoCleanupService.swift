import Foundation
import OSLog
import SwiftData

@MainActor
final class TranscriptionAutoCleanupService {
    static let shared = TranscriptionAutoCleanupService()

    private let logger = Logger(subsystem: "com.arcusis.zerm", category: "TranscriptionAutoCleanupService")
    private var modelContext: ModelContext?

    nonisolated private static let keyIsEnabled = "IsTranscriptionCleanupEnabled"
    private let keyRetentionMinutes = "TranscriptionRetentionMinutes"

    private let defaultRetentionMinutes: Int = 24 * 60

    /// An unset key must not read as 0: `integer(forKey:)` returns 0 for a missing value,
    /// which reads as "Immediately" and wiped the entire history. An explicit 0 is the
    /// user actually picking "Immediately" and is honoured.
    private var retentionMinutes: Int {
        (UserDefaults.standard.object(forKey: keyRetentionMinutes) as? Int) ?? defaultRetentionMinutes
    }

    private var recordingsDirectory: URL {
        AppStoragePaths.root
            .appendingPathComponent("Recordings")
    }

    private init() {}

    nonisolated static func canSweep(_ container: ModelContainer) -> Bool {
        !container.configurations.isEmpty && container.configurations.allSatisfy { !$0.isStoredInMemoryOnly }
    }

    func startMonitoring(modelContext: ModelContext) {
        guard Self.canSweep(modelContext.container) else { return }
        self.modelContext = modelContext

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleTranscriptionCompleted(_:)),
            name: .transcriptionCompleted,
            object: nil
        )

        if UserDefaults.standard.bool(forKey: Self.keyIsEnabled) {
            let modelContainer = modelContext.container
            let effectiveMinutes = max(retentionMinutes, 0)
            let recordingsDirectory = recordingsDirectory
            Task.detached(priority: .utility) {
                await Self.sweepOldTranscriptions(
                    modelContainer: modelContainer,
                    effectiveMinutes: effectiveMinutes
                )
                await Self.cleanupOrphanAudioFiles(
                    modelContainer: modelContainer,
                    recordingsDirectory: recordingsDirectory
                )
            }
        }
    }

    func stopMonitoring() {
        NotificationCenter.default.removeObserver(self, name: .transcriptionCompleted, object: nil)
    }

    func runManualCleanup(modelContext: ModelContext) async {
        guard Self.canSweep(modelContext.container) else { return }
        let modelContainer = modelContext.container
        let effectiveMinutes = max(retentionMinutes, 0)
        await Task.detached(priority: .utility) {
            await Self.sweepOldTranscriptions(
                modelContainer: modelContainer,
                effectiveMinutes: effectiveMinutes
            )
        }.value
    }

    @objc private func handleTranscriptionCompleted(_ notification: Notification) {
        let isEnabled = UserDefaults.standard.bool(forKey: Self.keyIsEnabled)
        guard isEnabled else { return }

        if retentionMinutes > 0 {
            if let modelContext = self.modelContext {
                let modelContainer = modelContext.container
                let effectiveMinutes = max(retentionMinutes, 0)
                Task.detached(priority: .utility) {
                    await Self.sweepOldTranscriptions(
                        modelContainer: modelContainer,
                        effectiveMinutes: effectiveMinutes
                    )
                }
            }
            return
        }

        guard let transcription = notification.object as? Transcription,
            let modelContext = self.modelContext
        else {
            logger.error("Invalid transcription or missing model context")
            return
        }

        if RecordingAudioStore.shouldPreserveAudio(status: transcription.transcriptionStatus) {
            return
        }

        do {
            try FileTranscriptStore.recordings.deleteHistory([transcription], in: modelContext) {
                try modelContext.save()
            }
            NotificationCenter.default.post(name: .transcriptionDeleted, object: nil)
        } catch {
            logger.error("Failed to save after transcription deletion: \(error.localizedDescription, privacy: .public)")
        }
    }

    nonisolated private static func sweepOldTranscriptions(
        modelContainer: ModelContainer,
        effectiveMinutes: Int
    ) async {
        guard Self.canSweep(modelContainer), UserDefaults.standard.bool(forKey: Self.keyIsEnabled) else {
            return
        }

        let cutoffDate = Date().addingTimeInterval(-Double(effectiveMinutes) * 60)
        let logger = Logger(subsystem: "com.arcusis.zerm", category: "TranscriptionAutoCleanupService")

        do {
            let backgroundContext = ModelContext(modelContainer)

            let descriptor = FetchDescriptor<Transcription>(
                predicate: #Predicate<Transcription> { transcription in
                    transcription.timestamp < cutoffDate
                }
            )
            let items = try backgroundContext.fetch(descriptor)
            let expired = items.filter { !RecordingAudioStore.shouldPreserveAudio(status: $0.transcriptionStatus) }
            let deletedCount = expired.count
            if deletedCount > 0 {
                try FileTranscriptStore.recordings.deleteHistory(expired, in: backgroundContext) {
                    try backgroundContext.save()
                }
                logger.notice("Cleaned up \(deletedCount, privacy: .public) old transcription(s)")
                await MainActor.run {
                    NotificationCenter.default.post(name: .transcriptionDeleted, object: nil)
                }
            }
        } catch {
            logger.error("Failed during transcription cleanup: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Deletes audio files in Recordings directory that have no corresponding Transcription record
    nonisolated private static func cleanupOrphanAudioFiles(
        modelContainer: ModelContainer,
        recordingsDirectory: URL
    ) async {
        guard Self.canSweep(modelContainer), UserDefaults.standard.bool(forKey: Self.keyIsEnabled) else {
            return
        }

        let logger = Logger(subsystem: "com.arcusis.zerm", category: "TranscriptionAutoCleanupService")

        do {
            let backgroundContext = ModelContext(modelContainer)

            var descriptor = FetchDescriptor<Transcription>()
            descriptor.propertiesToFetch = [\.id, \.audioFileURL]

            let transcriptions = try backgroundContext.fetch(descriptor)
            var referencedFiles = Set(
                transcriptions.compactMap { transcription -> String? in
                    guard let urlString = transcription.audioFileURL,
                        let url = URL(string: urlString)
                    else { return nil }
                    return url.lastPathComponent
                })
            // File transcriptions keep their structured transcript beside the audio.
            referencedFiles.formUnion(transcriptions.map { FileTranscriptStore.fileName(for: $0.id) })

            guard FileManager.default.fileExists(atPath: recordingsDirectory.path) else { return }
            let filesInDirectory = try FileManager.default.contentsOfDirectory(
                at: recordingsDirectory,
                includingPropertiesForKeys: nil
            )

            var deletedCount = 0
            for fileURL in filesInDirectory {
                let fileName = fileURL.lastPathComponent
                if referencedFiles.contains(fileName) { continue }
                if RecordingAudioStore.isWithinOrphanGrace(fileURL) { continue }
                let suffix = fileName.hasSuffix(".segments.json") ? ".segments.json" : ".wav"
                guard fileName.hasSuffix(suffix),
                    let id = UUID(
                        uuidString: String(fileName.dropLast(suffix.count)).replacingOccurrences(
                            of: "retranscribed_", with: "")),
                    !FileManager.default.fileExists(
                        atPath: FileTranscriptStore(directory: recordingsDirectory).pendingURL(id).path),
                    try fileURL.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true
                else { continue }
                do {
                    try FileManager.default.removeItem(at: fileURL)
                    deletedCount += 1
                } catch {
                    logger.error("Could not remove unreferenced recording")
                }
            }

            if deletedCount > 0 {
                logger.notice("Cleaned up \(deletedCount, privacy: .public) orphan audio file(s)")
            }
        } catch {
            logger.error("Failed during orphan audio cleanup: \(error.localizedDescription, privacy: .public)")
        }
    }
}
