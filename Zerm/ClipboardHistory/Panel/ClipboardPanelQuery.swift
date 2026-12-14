import Foundation

enum ClipboardPanelSort: String, CaseIterable, Identifiable {
    case lastCopy
    case firstCopy
    case copyCount
    case size

    var id: String { rawValue }
    var engineSort: ClipboardHistorySort { ClipboardHistorySort(rawValue: rawValue) ?? .lastCopy }
}

enum ClipboardPanelDateFilter: String, CaseIterable, Identifiable, Sendable {
    case anytime, today, week, month
    var id: String { rawValue }
}

enum ClipboardPanelRailFilter: Equatable, Sendable {
    case history
    case favorites
    case text
    case kind(ClipboardItemKind)
}

struct ClipboardPanelFilters: Equatable, Sendable {
    var kinds: Set<ClipboardItemKind> = []
    var sourceApps: Set<String> = []
}

struct ClipboardPanelQuery: Equatable {
    var text = ""
    var filters = ClipboardPanelFilters()

    static func parse(_ value: String) -> ClipboardPanelQuery {
        var query = ClipboardPanelQuery()
        var terms: [String] = []
        for token in value.split(whereSeparator: \.isWhitespace) {
            let part = String(token)
            if part.localizedCaseInsensitiveHasPrefix("kind:"),
                let kind = ClipboardItemKind.allCases.first(where: {
                    $0.rawValue.localizedCaseInsensitiveCompare(String(part.dropFirst(5))) == .orderedSame
                })
            {
                query.filters.kinds.insert(kind)
            } else if part.localizedCaseInsensitiveHasPrefix("app:") {
                let value = String(part.dropFirst(4)).removingPercentEncoding ?? String(part.dropFirst(4))
                query.filters.sourceApps.insert(value.localizedLowercase)
            } else {
                terms.append(part)
            }
        }
        query.text = terms.joined(separator: " ")
        return query
    }
}

extension String {
    fileprivate func localizedCaseInsensitiveHasPrefix(_ prefix: String) -> Bool {
        range(of: prefix, options: [.anchored, .caseInsensitive, .diacriticInsensitive], locale: .current) != nil
    }
}
