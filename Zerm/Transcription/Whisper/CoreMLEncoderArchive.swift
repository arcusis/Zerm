import Foundation
import ZIPFoundation

/// Installs a downloaded Core ML encoder archive without trusting anything in it.
///
/// Only the encoder's own directory tree is written. Extraction happens in a private staging
/// directory, and an encoder already installed is replaced only once the new one is complete.
enum CoreMLEncoderArchive {
    struct Limits {
        var entryCount = 64
        /// The largest pinned encoder unpacks to 1.3 GB.
        var byteCount: UInt64 = 2 << 30
    }

    enum Failure: Error, Equatable {
        case unexpectedEntry
        case tooLarge
        case corrupt
        case incomplete
    }

    /// Files a compiled Core ML encoder cannot load without.
    static let requiredFiles = ["coremldata.bin", "model.mil", "weights/weight.bin"]

    private struct Item {
        let entry: Entry
        /// Relative to the encoder directory; empty for the directory itself.
        let path: String
    }

    /// The pinned large-v2 archive names its folder after plain "large".
    static func rootName(forModelNamed modelName: String) -> String {
        let stem = modelName == "ggml-large-v2" ? "ggml-large" : modelName
        return "\(stem)-encoder.mlmodelc"
    }

    @discardableResult
    static func install(
        zipAt zipURL: URL,
        modelName: String,
        into modelsDirectory: URL,
        limits: Limits = Limits()
    ) async throws -> URL {
        let fileManager = FileManager.default
        let archive = try Archive(url: zipURL, accessMode: .read)
        let items = try items(in: archive, root: rootName(forModelNamed: modelName), limits: limits)

        let staging = modelsDirectory.appendingPathComponent(".coreml-staging-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(
            at: staging, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fileManager.removeItem(at: staging) }

        let directoryName = "\(modelName)-encoder.mlmodelc"
        let staged = staging.appendingPathComponent(directoryName, isDirectory: true)
        try extract(items, of: archive, into: staged)
        guard requiredFiles.allSatisfy({ fileManager.fileExists(atPath: staged.appendingPathComponent($0).path) })
        else {
            throw Failure.incomplete
        }

        let destination = modelsDirectory.appendingPathComponent(directoryName, isDirectory: true)
        if fileManager.fileExists(atPath: destination.path) {
            _ = try fileManager.replaceItemAt(destination, withItemAt: staged)
        } else {
            try fileManager.moveItem(at: staged, to: destination)
        }
        return destination
    }

    /// Validates every entry before anything is written.
    private static func items(in archive: Archive, root: String, limits: Limits) throws -> [Item] {
        var items: [Item] = []
        var seenPaths: Set<String> = []
        var entryCount = 0
        var byteCount: UInt64 = 0

        for entry in archive {
            entryCount += 1
            guard entryCount <= limits.entryCount else { throw Failure.tooLarge }
            guard entry.type != .symlink else { throw Failure.unexpectedEntry }

            let components = try components(of: entry.path)
            // Finder metadata that some pinned archives carry. Never written.
            if components.first == "__MACOSX" { continue }
            guard components.first == root else { throw Failure.unexpectedEntry }

            let path = components.dropFirst().joined(separator: "/")
            guard !path.isEmpty || entry.type == .directory,
                seenPaths.insert(path.lowercased()).inserted
            else { throw Failure.unexpectedEntry }

            let (total, overflow) = byteCount.addingReportingOverflow(entry.uncompressedSize)
            guard !overflow, total <= limits.byteCount else { throw Failure.tooLarge }
            byteCount = total
            items.append(Item(entry: entry, path: path))
        }
        return items
    }

    private static func components(of entryPath: String) throws -> [String] {
        var components = entryPath.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        if entryPath.hasSuffix("/") { components.removeLast() }
        guard !components.isEmpty,
            !entryPath.contains("\\"),
            !entryPath.contains("\0"),
            components.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." })
        else {
            throw Failure.unexpectedEntry
        }
        return components
    }

    private static func extract(_ items: [Item], of archive: Archive, into directory: URL) throws {
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)

        for item in items where !item.path.isEmpty {
            let target = directory.appendingPathComponent(item.path)
            if item.entry.type == .directory {
                try fileManager.createDirectory(at: target, withIntermediateDirectories: true)
                continue
            }
            try fileManager.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data().write(to: target, options: .withoutOverwriting)
            try write(item.entry, of: archive, to: target)
        }
    }

    /// Writes no more than the size the entry declares, whatever its data inflates to.
    private static func write(_ entry: Entry, of archive: Archive, to target: URL) throws {
        let handle = try FileHandle(forWritingTo: target)
        defer { try? handle.close() }

        var written: UInt64 = 0
        let checksum = try archive.extract(entry) { data in
            try Task.checkCancellation()
            written += UInt64(data.count)
            guard written <= entry.uncompressedSize else { throw Failure.tooLarge }
            try handle.write(contentsOf: data)
        }
        guard written == entry.uncompressedSize, checksum == entry.checksum else { throw Failure.corrupt }
    }
}
