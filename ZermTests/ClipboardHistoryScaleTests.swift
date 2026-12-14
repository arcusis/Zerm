import AppKit
import Darwin
import Foundation
import ImageIO
import Testing

@testable import Zerm

@Suite(.serialized)
struct ClipboardHistoryScaleTests {
    @Test func tighteningStorageLimitsPreservesNewestItemsAcrossReopen() async throws {
        let suite = "ClipboardEvictionTests.\(UUID().uuidString)"
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }
        defaults.set(2_000, forKey: ClipboardHistorySettings.Keys.retentionCount)
        let key = Data(repeating: 7, count: 32)
        let store = try ClipboardHistoryStore(directoryURL: directory, keyData: key, defaults: defaults)
        let source = ClipboardSourceApp(bundleIdentifier: "test.eviction", name: "Eviction")
        let now = Date()
        let rows = (0..<1_000).map { index -> ClipboardItem in
            let value = String(format: "row-%04d", index)
            let date = now.addingTimeInterval(Double(index) - 1_000)
            return ClipboardItem(
                contentHash: value, kind: index.isMultiple(of: 2) ? .plainText : .other,
                representations: [
                    ClipboardRepresentation(type: NSPasteboard.PasteboardType.string.rawValue, data: Data(value.utf8))
                ],
                preview: value, createdAt: date, lastUsedAt: date, sourceApp: source
            )
        }
        _ = try await store.captureBatch(rows, now: now)
        try await store.flushPendingWrites()
        #expect(try await store.totalCount() == rows.count)
        defaults.set(
            [ClipboardItemKind.plainText.rawValue: 16], forKey: ClipboardHistorySettings.Keys.maximumSizeByKind)
        defaults.set(48, forKey: ClipboardHistorySettings.Keys.maximumStorageSize)
        let start = ProcessInfo.processInfo.systemUptime
        try await store.cleanupExpired(now: now)
        print("Eviction of 994 items (ms): \((ProcessInfo.processInfo.systemUptime - start) * 1_000)")
        let expected = Set([999, 998, 997, 996, 995, 993].map { rows[$0].preview })
        #expect(Set(try await store.recent().map(\.preview)) == expected)
        let reopened = try ClipboardHistoryStore(directoryURL: directory, keyData: key, defaults: defaults)
        #expect(Set(try await reopened.recent().map(\.preview)) == expected)
    }

    @Test func tenThousandItemsCaptureAndSearchStayWithinBounds() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            "clipboard-scale-\(UUID().uuidString)")
        let suite = "ClipboardHistoryScaleTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer {
            try? FileManager.default.removeItem(at: directory)
            defaults.removePersistentDomain(forName: suite)
        }
        defaults.set(12_000, forKey: ClipboardHistorySettings.Keys.retentionCount)
        let store = try ClipboardHistoryStore(
            directoryURL: directory, keyData: Data(repeating: 9, count: 32), defaults: defaults)
        let source = ClipboardSourceApp(bundleIdentifier: "test.scale", name: "Scale Test")
        let now = Date()
        let items = (0..<10_000).map { index in
            ClipboardItem(
                contentHash: "scale-\(index)", kind: .other,
                representations: [
                    ClipboardRepresentation(
                        type: NSPasteboard.PasteboardType.string.rawValue, data: Data("scale row \(index)".utf8))
                ],
                preview: "scale row \(index)", createdAt: now.addingTimeInterval(Double(index)),
                lastUsedAt: now.addingTimeInterval(Double(index)), sourceApp: source
            )
        }
        let memoryBefore = Self.residentMemory()
        let captureStart = ProcessInfo.processInfo.systemUptime
        _ = try await store.captureBatch(items, now: now)
        try await store.flushPendingWrites()
        let captureMilliseconds = (ProcessInfo.processInfo.systemUptime - captureStart) * 1_000

        let searchStart = ProcessInfo.processInfo.systemUptime
        let results = try await store.search(text: "scale row 9999")
        let searchMilliseconds = (ProcessInfo.processInfo.systemUptime - searchStart) * 1_000

        let reloaded = try ClipboardHistoryStore(
            directoryURL: directory, keyData: Data(repeating: 9, count: 32), defaults: defaults)
        let loadStart = ProcessInfo.processInfo.systemUptime
        let loadedCount = try await reloaded.totalCount()
        let loadMilliseconds = (ProcessInfo.processInfo.systemUptime - loadStart) * 1_000
        let pageStart = ProcessInfo.processInfo.systemUptime
        let firstPage = try await reloaded.sortedPage(.lastCopy, offset: 0, limit: 100)
        let totalCount = try await reloaded.totalCount()
        let firstPageMilliseconds = (ProcessInfo.processInfo.systemUptime - pageStart) * 1_000
        let memoryDelta = max(0, Self.residentMemory() - memoryBefore)

        let measurements =
            "capture_10000_ms=\(Int(captureMilliseconds))\nsearch_ms=\(String(format: "%.2f", searchMilliseconds))\ncold_store_load_ms=\(String(format: "%.2f", loadMilliseconds))\nfirst_page_plus_count_ms=\(String(format: "%.2f", firstPageMilliseconds))\nresident_delta_mib=\(memoryDelta / 1_048_576)\n"
        print("Clipboard scale: \(measurements.replacingOccurrences(of: "\n", with: "; "))")
        #expect(results.first?.preview == "scale row 9999")
        #expect(firstPage.count == 100)
        #expect(loadedCount == 10_000)
        #expect(totalCount == 10_000)
        #expect(firstPageMilliseconds < 150, "10,000-item first page plus count took \(firstPageMilliseconds) ms")
        #expect(searchMilliseconds < 150, "10,000-item search took \(searchMilliseconds) ms")
        #expect(memoryDelta < 512 * 1_048_576, "10,000-item resident growth was \(memoryDelta) bytes")
    }

    @Test func captureCreatesThumbnailNoLargerThan320Pixels() throws {
        let bitmap = try #require(
            NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: 1_600, pixelsHigh: 1_200,
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
            ))
        bitmap.size = NSSize(width: 1_600, height: 1_200)
        let sourceData = try #require(bitmap.representation(using: .png, properties: [:]))
        let item = try #require(
            ClipboardItem.capture(
                representations: [ClipboardRepresentation(type: "public.png", data: sourceData)],
                sourceApp: ClipboardSourceApp(bundleIdentifier: "test.scale", name: "Scale Test")
            ))
        let thumbnailData = try #require(item.thumbnailData)
        let source = try #require(CGImageSourceCreateWithData(thumbnailData as CFData, nil))
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        #expect(max(image.width, image.height) <= 320)
    }

    @Test func thumbnailIsEncryptedAndLoadedForHistoryPage() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            "clipboard-thumbnail-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let key = Data(repeating: 3, count: 32)
        let source = ClipboardSourceApp(bundleIdentifier: "test.scale", name: "Scale Test")
        let sourceData = try Self.largePNG()
        let item = try #require(
            ClipboardItem.capture(
                representations: [ClipboardRepresentation(type: "public.png", data: sourceData)], sourceApp: source
            ))
        let store = try ClipboardHistoryStore(directoryURL: directory, keyData: key)
        let saved = try await store.capture(item)
        try await store.flushPendingWrites()

        let encryptedThumbnail = try Data(
            contentsOf: directory.appendingPathComponent("\(saved.id.uuidString).thumb.enc"))
        let thumbnailData = try #require(item.thumbnailData)
        #expect(encryptedThumbnail.range(of: thumbnailData) == nil)
        let reloaded = try ClipboardHistoryStore(directoryURL: directory, keyData: key)
        let page = try await reloaded.recentPage(limit: 10)
        let thumbnail = try #require(page.first?.thumbnailData)
        #expect(thumbnail.count < sourceData.count)
    }

    @Test func storeSkipsItemsAboveConfiguredMaximum() async throws {
        let suite = "ClipboardHistorySizeTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(10, forKey: ClipboardHistorySettings.Keys.maximumItemSize)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            "clipboard-size-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try ClipboardHistoryStore(
            directoryURL: directory, keyData: Data(repeating: 4, count: 32), defaults: defaults)
        let item = try #require(
            ClipboardItem.capture(
                representations: [
                    ClipboardRepresentation(
                        type: NSPasteboard.PasteboardType.string.rawValue, data: Data(repeating: 65, count: 11))
                ],
                sourceApp: ClipboardSourceApp(bundleIdentifier: "test.scale", name: "Scale Test"),
                maximumSize: 100
            ))
        do {
            _ = try await store.capture(item)
            Issue.record("Oversized item was captured")
        } catch ClipboardHistoryStoreCaptureError.itemTooLarge {
            #expect(try await store.totalCount() == 0)
        }
    }

    private static func residentMemory() -> Int64 {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        return Int64(usage.ru_maxrss)
    }

    private static func largePNG() throws -> Data {
        let bitmap = try #require(
            NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: 1_600, pixelsHigh: 1_200,
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
            ))
        bitmap.size = NSSize(width: 1_600, height: 1_200)
        let context = try #require(NSGraphicsContext(bitmapImageRep: bitmap))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        NSColor.systemPurple.setFill()
        NSBezierPath(rect: NSRect(x: 0, y: 0, width: 1_600, height: 1_200)).fill()
        context.flushGraphics()
        NSGraphicsContext.restoreGraphicsState()
        return try #require(bitmap.representation(using: .png, properties: [:]))
    }
}
