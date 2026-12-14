import Foundation
import Testing

@testable import Zerm

struct ClipboardDetailCacheTests {
    private func item(id: UUID = UUID(), size: Int) -> ClipboardItem {
        ClipboardItem(
            id: id, contentHash: "sample", kind: .plainText,
            representations: [ClipboardRepresentation(type: "public.utf8-plain-text", data: Data(count: size))],
            thumbnailData: Data(count: 1), preview: "sample",
            sourceApp: ClipboardSourceApp(bundleIdentifier: nil, name: nil))
    }

    @Test func cacheTracksReplacementsAndEvictsLeastRecentlyRead() {
        var cache = ClipboardDetailCache(countLimit: 2, byteLimit: 10)
        let first = item(size: 2)
        let second = item(size: 2)
        cache.insert(first)
        cache.insert(second)
        let hit = cache.item(for: first.id)
        #expect(hit?.id == first.id)
        let third = item(size: 3)
        cache.insert(third)
        let miss = cache.item(for: second.id)
        #expect(miss == nil)
        #expect(cache.metrics.bytes == 7)
        cache.insert(item(id: first.id, size: 5))
        #expect(cache.metrics.bytes == 10)
        cache.insert(item(id: first.id, size: 7))
        #expect(cache.metrics.bytes == 8)
        #expect(cache.metrics.count == 1)
        cache.insert(item(id: first.id, size: 10))
        #expect(cache.metrics.bytes == 0)
        #expect(cache.metrics.count == 0)
    }
}
