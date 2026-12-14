import Foundation

extension ClipboardHistoryStore {
    struct Metadata: Codable {
        let id: UUID
        var contentHash: String
        var kind: ClipboardItemKind
        var preview: String
        var createdAt: Date
        var lastCopiedAt: Date? = nil
        var lastUsedAt: Date
        var useCount: Int
        var isPinned: Bool
        var isFavorite: Bool
        var collectionID: UUID?
        var title: String?
        var tagIDs: [UUID]? = nil
        var favoriteOrder: Int? = nil
        var payloadSize: Int? = nil
        var recognizedText: String? = nil
        var barcodePayloads: [String]? = nil
        var sourceApp: ClipboardSourceApp
    }
}

/// Selects items for removal from one snapshot. Only the store mutates indexes or deletes files.
struct ClipboardRetentionPolicy {
    typealias Row = ClipboardHistoryStore.Metadata

    private let itemLimit: Int
    private let countLimit: Int
    private let storageLimit: Int64
    private let keepFavorites: Bool
    private let keepTagged: Bool
    private let periods: [String: ClipboardRetentionPeriod]
    private let sizeLimits: [String: Int]

    init(defaults: UserDefaults) {
        typealias Settings = ClipboardHistorySettings
        itemLimit = Settings.maximumItemSize(in: defaults)
        countLimit = Settings.retentionCount(in: defaults)
        storageLimit = Settings.maximumStorageSize(in: defaults)
        keepFavorites = Settings.bool(Settings.Keys.keepFavoritesOnClear, in: defaults, defaultValue: true)
        keepTagged = Settings.bool(Settings.Keys.keepTaggedOnClear, in: defaults, defaultValue: true)
        periods = Settings.retentionByKind(in: defaults).compactMapValues(ClipboardRetentionPeriod.init(storageValue:))
        sizeLimits = Settings.maximumSizeByKind(in: defaults)
    }

    func evictions(in rows: [Row], now: Date) -> Set<UUID> {
        var removed = Set<UUID>()
        var candidates: [Row] = []
        for row in rows {
            // The per-item cap applies even to pinned items.
            if (row.payloadSize ?? 0) > itemLimit {
                removed.insert(row.id)
                continue
            }
            guard !row.isPinned, !(keepFavorites && row.isFavorite), !(keepTagged && row.hasTags) else { continue }
            let period = periods[row.kind.rawValue] ?? ClipboardHistoryEngineSettings.defaultRetentionPeriod
            let expires =
                period.dayCount.map { days in
                    (row.lastCopiedAt ?? row.lastUsedAt) < now.addingTimeInterval(-Double(days) * 86_400)
                } ?? (period == .never)
            if expires {
                removed.insert(row.id)
            } else {
                candidates.append(row)
            }
        }
        if candidates.count > countLimit {
            candidates.sort { $0.lastUsedAt > $1.lastUsedAt }
            for row in candidates.dropFirst(countLimit) { removed.insert(row.id) }
        }
        enforceStorageLimits(in: rows, removed: &removed)
        return removed
    }

    private func enforceStorageLimits(in rows: [Row], removed: inout Set<UUID>) {
        var total: Int64 = 0
        var sizes: [ClipboardItemKind: Int64] = [:]
        for row in rows where !removed.contains(row.id) {
            let bytes = Int64(row.payloadSize ?? 0)
            total += bytes
            sizes[row.kind, default: 0] += bytes
        }
        let exceeded = sizes.filter { kind, size in
            guard let limit = sizeLimits[kind.rawValue], limit > 0 else { return false }
            return size > limit
        }
        guard total > storageLimit || !exceeded.isEmpty else { return }

        // Size limits prefer unmarked items. Pins count toward storage but cannot be evicted.
        let ordered = rows.filter { !$0.isPinned && !removed.contains($0.id) }.sorted {
            let left = $0.isFavorite || $0.hasTags
            let right = $1.isFavorite || $1.hasTags
            return left == right ? $0.lastUsedAt < $1.lastUsedAt : !left
        }
        for (kind, size) in exceeded {
            guard let limit = sizeLimits[kind.rawValue] else { continue }
            var remaining = size
            for row in ordered where row.kind == kind {
                guard remaining > limit else { break }
                removed.insert(row.id)
                let bytes = Int64(row.payloadSize ?? 0)
                remaining -= bytes
                total -= bytes
            }
        }
        for row in ordered {
            guard total > storageLimit else { break }
            if removed.insert(row.id).inserted { total -= Int64(row.payloadSize ?? 0) }
        }
    }
}

extension ClipboardHistoryStore.Metadata {
    fileprivate var hasTags: Bool { tagIDs?.isEmpty == false }
}
