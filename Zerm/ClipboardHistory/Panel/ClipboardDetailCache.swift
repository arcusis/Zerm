import Foundation

/// Main-actor panel state. Read access promotes a detail to the end of the eviction order.
struct ClipboardDetailCache {
    private struct Entry {
        let item: ClipboardItem
        let bytes: Int
    }

    private let countLimit: Int
    private let byteLimit: Int
    private var entries: [UUID: Entry] = [:]
    private var order: [UUID] = []
    private var bytes = 0

    init(countLimit: Int = 12, byteLimit: Int = 16 * 1024 * 1024) {
        self.countLimit = countLimit
        self.byteLimit = byteLimit
    }

    var metrics: (count: Int, bytes: Int) { (entries.count, bytes) }

    mutating func item(for id: UUID) -> ClipboardItem? {
        guard let entry = entries[id] else { return nil }
        order.removeAll { $0 == id }
        order.append(id)
        return entry.item
    }

    mutating func insert(_ item: ClipboardItem) {
        remove(item.id)
        let size = item.representations.reduce(item.thumbnailData?.count ?? 0) { $0 + $1.data.count }
        guard size <= byteLimit else { return }
        entries[item.id] = Entry(item: item, bytes: size)
        order.append(item.id)
        bytes += size
        while entries.count > countLimit || bytes > byteLimit, let oldest = order.first {
            remove(oldest)
        }
    }

    mutating func remove(_ id: UUID) {
        guard let previous = entries.removeValue(forKey: id) else { return }
        bytes -= previous.bytes
        order.removeAll { $0 == id }
    }
}
