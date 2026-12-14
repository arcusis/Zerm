import Foundation
import SwiftData
import os

/// JSON sidecars holding the structured transcript of a file transcription, stored beside its
/// History recording as `<transcription id>.segments.json`.
///
/// The History row keeps the speaker-labelled plain text; the sidecar keeps the timed segments
/// and speaker names the transcript viewer and exports need. Every path that deletes a
/// `Transcription` also removes its sidecar.
struct FileTranscriptStore: Sendable {
    let directory: URL

    /// `AppStoragePaths.root/Recordings`, where dictation audio also lives.
    static var recordings: FileTranscriptStore {
        FileTranscriptStore(directory: AppStoragePaths.root.appendingPathComponent("Recordings", isDirectory: true))
    }

    static func fileName(for transcriptionID: UUID) -> String {
        "\(transcriptionID.uuidString).segments.json"
    }

    func url(for transcriptionID: UUID) -> URL {
        directory.appendingPathComponent(Self.fileName(for: transcriptionID))
    }

    /// Where `FileTranscriptionHistory` keeps the transcribed file's audio.
    func audioURL(for transcriptionID: UUID) -> URL {
        directory.appendingPathComponent("\(transcriptionID.uuidString).wav")
    }

    func save(_ transcript: FileTranscript) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(transcript).write(to: url(for: transcript.transcriptionID), options: .atomic)
    }

    /// Whether a History row came from Transcribe File and can open its full transcript.
    func hasTranscript(for transcriptionID: UUID) -> Bool {
        FileManager.default.fileExists(atPath: url(for: transcriptionID).path)
    }

    func load(_ transcriptionID: UUID) -> FileTranscript? {
        guard let data = try? Data(contentsOf: url(for: transcriptionID)) else { return nil }
        return try? JSONDecoder().decode(FileTranscript.self, from: data)
    }

    func pendingURL(_ id: UUID) -> URL {
        directory.appendingPathComponent("\(id.uuidString).pending-import")
    }

    /// Cleanup owns only files beneath Recordings. Never follow an imported row's
    /// absolute URL outside this directory, or remove a directory recursively.
    func removeFiles(id: UUID, audio: String?) throws {
        var files = [pendingURL(id), url(for: id)]
        if let audio, let file = URL(string: audio), file.isFileURL,
            file.deletingLastPathComponent().standardizedFileURL.path == directory.standardizedFileURL.path,
            file.pathExtension.lowercased() == "wav"
        {
            files.append(file)
        }
        for file in files {
            do {
                let properties = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                guard properties.isRegularFile == true, properties.isSymbolicLink != true else { continue }
                try FileManager.default.removeItem(at: file)
            } catch CocoaError.fileNoSuchFile { continue } catch CocoaError.fileReadNoSuchFile { continue }
        }
    }

    /// Keep the files until the database transaction commits. Callers must not
    /// announce deletion on failure. Remaining files can be swept after the grace period.
    func deleteHistory(_ rows: [Transcription], in context: ModelContext, save: () throws -> Void) throws {
        guard !rows.isEmpty else { return }
        let entries = rows.map { ($0.id, $0.audioFileURL) }
        // An already committed import must never be resurrected by its stale marker.
        for (id, _) in entries where FileManager.default.fileExists(atPath: pendingURL(id).path) {
            try FileManager.default.removeItem(at: pendingURL(id))
        }
        // Avoid rolling back unrelated edits if deletion cannot be committed.
        if context.hasChanges { try context.save() }
        for row in rows { context.delete(row) }
        do { try save() } catch {
            context.rollback()
            throw error
        }
        for (id, audio) in entries { try removeFiles(id: id, audio: audio) }
    }

    func remove(_ transcriptionID: UUID) {
        let url = url(for: transcriptionID)
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        try? FileManager.default.removeItem(at: url)
    }
}

/// Saves finished file transcripts into History: the converted audio moves into the recordings
/// folder so History playback works, the plain text goes into a `Transcription` row, and the
/// structured transcript into its sidecar.
@MainActor
struct FileTranscriptionHistory {
    let modelContext: ModelContext
    let store: FileTranscriptStore
    /// Posts the History notifications and records usage. Tests pass a no-op so they never
    /// touch the app's usage store or its cleanup observers.
    var didSave: @MainActor (Transcription) -> Void = { transcription in
        NotificationCenter.default.post(name: .transcriptionCreated, object: transcription)
        NotificationCenter.default.post(name: .transcriptionCompleted, object: transcription)
        UsageStatsService.shared.record(transcription)
    }

    private let logger = Logger(subsystem: "com.arcusis.zerm", category: "FileTranscriptionHistory")

    func save(_ transcript: FileTranscript, audio: URL, transcriptionDuration: TimeInterval) throws {
        let id = transcript.transcriptionID
        let audioDestination = store.audioURL(for: id)
        let manager = FileManager.default
        try manager.createDirectory(at: store.directory, withIntermediateDirectories: true)
        guard !manager.fileExists(atPath: audioDestination.path),
            !store.hasTranscript(for: id), try !hasRow(id: id)
        else {
            throw CocoaError(.fileWriteFileExists)
        }
        // Publish the audio last. A complete pair can be replayed after process
        // death, but an unrelated sidecar is never evidence of an unfinished import.
        let marker = store.pendingURL(id)
        try JSONEncoder().encode(transcriptionDuration).write(to: marker, options: .atomic)
        do {
            try store.save(transcript)
            try manager.moveItem(at: audio, to: audioDestination)
        } catch {
            store.remove(id)
            try? manager.removeItem(at: marker)
            throw error
        }
        try commit(transcript, duration: transcriptionDuration)
    }

    private func hasRow(id: UUID) throws -> Bool {
        var query = FetchDescriptor<Transcription>(predicate: #Predicate { $0.id == id })
        query.fetchLimit = 1
        return try !modelContext.fetch(query).isEmpty
    }

    func recoverInterruptedImports() throws {
        let manager = FileManager.default
        guard manager.fileExists(atPath: store.directory.path) else { return }
        let markers = try manager.contentsOfDirectory(at: store.directory, includingPropertiesForKeys: nil)
        for marker in markers where marker.pathExtension == "pending-import" {
            guard let id = UUID(uuidString: marker.deletingPathExtension().lastPathComponent),
                marker.lastPathComponent == store.pendingURL(id).lastPathComponent
            else { continue }
            do {
                if try hasRow(id: id) {
                    try manager.removeItem(at: marker)
                    continue
                }
                let audio = store.audioURL(for: id)
                guard let transcript = store.load(id), transcript.transcriptionID == id,
                    !transcript.isEmpty, manager.fileExists(atPath: audio.path),
                    try audio.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true
                else {
                    logger.error("Incomplete file import. Preserving available files for recovery.")
                    continue
                }
                let duration = try JSONDecoder().decode(Double.self, from: Data(contentsOf: marker))
                try commit(transcript, duration: duration)
                logger.notice("Recovered interrupted file import.")
            } catch {
                logger.error("Could not reconcile pending file import. Will retry next launch.")
            }
        }
    }

    private func commit(_ transcript: FileTranscript, duration transcriptionDuration: TimeInterval) throws {
        let id = transcript.transcriptionID
        let audioDestination = store.audioURL(for: id)
        let transcription = Transcription(
            text: transcript.plainText,
            duration: transcript.duration,
            audioFileURL: audioDestination.absoluteString,
            transcriptionModelName: transcript.modelName,
            transcriptionDuration: transcriptionDuration,
            transcriptionStatus: .completed
        )
        transcription.id = id

        modelContext.insert(transcription)
        do {
            try modelContext.save()
        } catch {
            modelContext.delete(transcription)
            logger.error("File import database save failed. Keeping audio and transcript for recovery.")
            throw error
        }
        do { try FileManager.default.removeItem(at: store.pendingURL(id)) } catch {
            logger.error("Committed import marker will be reconciled on next launch.")
        }
        didSave(transcription)
    }

    /// Writes speaker renames to the sidecar and the History text. A row the user already
    /// deleted stays deleted.
    func update(_ transcript: FileTranscript) {
        let id = transcript.transcriptionID
        do {
            var descriptor = FetchDescriptor<Transcription>(predicate: #Predicate { $0.id == id })
            descriptor.fetchLimit = 1
            guard let transcription = try modelContext.fetch(descriptor).first else { return }
            try store.save(transcript)
            transcription.text = transcript.plainText
            try modelContext.save()
        } catch {
            logger.error("Could not save speaker names: \(error.localizedDescription, privacy: .public)")
        }
    }
}
