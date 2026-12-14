import Foundation

enum ClipboardRetentionPeriod: Codable, Equatable, Sendable {
    case never
    case unlimited
    case days(Int)

    static let choices: [ClipboardRetentionPeriod] = [
        .never, .days(1), .days(7), .days(30), .days(90), .days(180), .days(365), .unlimited,
    ]

    var dayCount: Int? {
        if case .days(let days) = self { return min(365, max(1, days)) }
        return nil
    }

    var storageValue: String {
        switch self {
        case .never: "never"
        case .unlimited: "unlimited"
        case .days(let days): "days:\(min(365, max(1, days)))"
        }
    }

    init?(storageValue: String) {
        switch storageValue {
        case "never": self = .never
        case "unlimited": self = .unlimited
        case "Never": self = .never
        case "Unlimited": self = .unlimited
        case "1 day": self = .days(1)
        case "3 days": self = .days(3)
        case "7 days": self = .days(7)
        case "14 days": self = .days(14)
        case "30 days": self = .days(30)
        case "90 days": self = .days(90)
        case "6 months": self = .days(180)
        case "1 year": self = .days(365)
        default:
            guard storageValue.hasPrefix("days:"),
                let days = Int(storageValue.dropFirst(5)), (1...365).contains(days)
            else { return nil }
            self = .days(days)
        }
    }
}

struct ClipboardTag: Codable, Identifiable, Equatable, Sendable {
    let id: UUID
    var name: String
    var colorHex: String

    init(id: UUID = UUID(), name: String, colorHex: String = "#808080") {
        self.id = id
        self.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        self.colorHex = colorHex
    }
}

enum ClipboardHistorySort: String, CaseIterable, Sendable {
    case lastCopy
    case firstCopy
    case copyCount
    case size
    case copySequence
}

enum ClipboardHistoryEngineSettings {
    static func retentionPeriod(for kind: ClipboardItemKind, defaults: UserDefaults = .standard)
        -> ClipboardRetentionPeriod
    {
        let values =
            defaults.dictionary(forKey: ClipboardHistorySettings.Keys.retentionByKind) as? [String: String] ?? [:]
        guard let value = values[kind.rawValue], let period = ClipboardRetentionPeriod(storageValue: value) else {
            return .days(90)
        }
        return period
    }

    static func setRetentionPeriod(
        _ period: ClipboardRetentionPeriod, for kind: ClipboardItemKind, defaults: UserDefaults = .standard
    ) {
        var values =
            defaults.dictionary(forKey: ClipboardHistorySettings.Keys.retentionByKind) as? [String: String] ?? [:]
        values[kind.rawValue] = period.storageValue
        defaults.set(values, forKey: ClipboardHistorySettings.Keys.retentionByKind)
    }

    static func maximumSize(for kind: ClipboardItemKind, defaults: UserDefaults = .standard) -> Int? {
        let value = ClipboardHistorySettings.maximumSizeByKind(in: defaults)[kind.rawValue] ?? 0
        return value > 0 ? value : nil
    }

    static func setMaximumSize(_ bytes: Int?, for kind: ClipboardItemKind) {
        var values = ClipboardHistorySettings.maximumSizeByKind
        values[kind.rawValue] = max(0, bytes ?? 0)
        ClipboardHistorySettings.maximumSizeByKind = values
    }

    static var sort: ClipboardHistorySort {
        get {
            let rawValue =
                UserDefaults.standard.string(forKey: ClipboardHistorySettings.Keys.sort)
                ?? ClipboardHistorySort.lastCopy.rawValue
            return ClipboardHistorySort(rawValue: rawValue) ?? .lastCopy
        }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: ClipboardHistorySettings.Keys.sort) }
    }

    static var copyMergeEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: ClipboardHistorySettings.Keys.copyMergeEnabled) }
        set { UserDefaults.standard.set(newValue, forKey: ClipboardHistorySettings.Keys.copyMergeEnabled) }
    }

    static var copyMergeSeparator: String {
        get {
            UserDefaults.standard.string(forKey: ClipboardHistorySettings.Keys.copyMergeSeparator) == " " ? " " : "\n"
        }
        set {
            UserDefaults.standard.set(
                newValue == " " ? " " : "\n", forKey: ClipboardHistorySettings.Keys.copyMergeSeparator)
        }
    }

    static var copyMergeUpdatesClipboard: Bool {
        get { UserDefaults.standard.bool(forKey: ClipboardHistorySettings.Keys.copyMergeUpdatesClipboard) }
        set { UserDefaults.standard.set(newValue, forKey: ClipboardHistorySettings.Keys.copyMergeUpdatesClipboard) }
    }

    static func shouldCapture(_ kind: ClipboardItemKind, defaults: UserDefaults = .standard) -> Bool {
        retentionPeriod(for: kind, defaults: defaults) != .never
    }
}

enum ClipboardHistoryCaptureError: Error {
    case retentionDisabled
}
