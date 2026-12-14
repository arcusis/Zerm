import Foundation
import Testing

@testable import Zerm

struct ClipboardRetentionPolicyTests {
    private typealias Row = ClipboardHistoryStore.Metadata
    private typealias Keys = ClipboardHistorySettings.Keys
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func item(age: TimeInterval, bytes: Int = 1) -> Row {
        let time = now.addingTimeInterval(-age)
        return Row(
            id: UUID(), contentHash: "fixture", kind: .plainText, preview: "text", createdAt: time,
            lastUsedAt: time, useCount: 1, isPinned: false, isFavorite: false,
            payloadSize: bytes, sourceApp: ClipboardSourceApp(bundleIdentifier: nil, name: nil)
        )
    }

    @Test func ageUsesCopyTimeAndReadsSettingsOncePerPass() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let kind = ClipboardItemKind.plainText.rawValue
        defaults.set([kind: "1 day"], forKey: Keys.retentionByKind)
        let policy = ClipboardRetentionPolicy(defaults: defaults)
        let boundary = item(age: 86_400)
        var copied = item(age: 86_401)
        copied.lastCopiedAt = now
        let expired = item(age: 86_401)
        let rows = [boundary, copied, expired]
        defaults.set([kind: "never"], forKey: Keys.retentionByKind)
        #expect(policy.evictions(in: rows, now: now) == [expired.id])
        let changed = ClipboardRetentionPolicy(defaults: defaults)
        #expect(changed.evictions(in: rows, now: now) == Set(rows.map(\.id)))
    }

    @Test func sizeLimitsCountPinsAndRespectProtectionOrder() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(5, forKey: Keys.maximumItemSize)
        defaults.set(6, forKey: Keys.maximumStorageSize)
        defaults.set([ClipboardItemKind.plainText.rawValue: 6], forKey: Keys.maximumSizeByKind)
        var pin = item(age: 60, bytes: 2)
        pin.isPinned = true
        var oversized = item(age: 90, bytes: 6)
        oversized.isPinned = true
        var favorite = item(age: 50, bytes: 2)
        favorite.isFavorite = true
        var tagged = item(age: 40, bytes: 2)
        tagged.tagIDs = [UUID()]
        var image = item(age: 20, bytes: 2)
        image.kind = .image
        let newest = item(age: 1, bytes: 2)
        let rows = [pin, oversized, favorite, tagged, image, newest]
        let removed = ClipboardRetentionPolicy(defaults: defaults).evictions(in: rows, now: now)
        #expect(removed == [oversized.id, image.id, newest.id])
    }

    @Test func countLimitKeepsLatestAndExemptsProtectedItems() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(1, forKey: Keys.retentionCount)
        var favorite = item(age: 100)
        favorite.isFavorite = true
        let old = item(age: 20)
        let recent = item(age: 1)
        let rows = [old, favorite, recent]
        let retained = ClipboardRetentionPolicy(defaults: defaults)
        #expect(retained.evictions(in: rows, now: now) == [old.id])
        defaults.set(false, forKey: Keys.keepFavoritesOnClear)
        let changed = ClipboardRetentionPolicy(defaults: defaults)
        #expect(changed.evictions(in: rows, now: now) == [old.id, favorite.id])
    }
}
