import Foundation

/// Parsed intent for a local, deterministic Shaar voice command.
enum ShaarVoiceCommandIntent: Equatable, Sendable {
    case switchSpace(query: String, allowFuzzy: Bool = true)
    case openURL(url: String)
    case newTab
}

/// Result of parsing a spoken utterance into a Shaar voice command.
enum ShaarVoiceCommandParseResult: Equatable, Sendable {
    case command(ShaarVoiceCommandIntent)
    case disallowed(understood: String)
    case noMatch(understood: String)
}

/// Result of matching a Space query against Shaar's Spaces list.
/// Only `.matched` (strictly 1 clear match) may execute.
enum ShaarSpaceMatchResult: Equatable, Sendable {
    case matched(ShaarLinkClient.SpaceInfo)
    case noMatch
    case ambiguous([ShaarLinkClient.SpaceInfo])
}

/// Pure, local, deterministic English + Hebrew parser and Space matcher for Shaar voice commands.
/// Uses no language model and never permits destructive or settings-changing commands.
enum ShaarVoiceCommandMatcher {
    /// Whole first words that are always disallowed (destructive or settings-changing actions).
    private static let disallowedFirstWords: Set<String> = [
        // English
        "close", "delete", "remove", "quit", "kill", "send",
        "settings", "preferences", "clear", "erase", "reset",
        // Hebrew
        "סגור", "תסגור", "לסגור",
        "מחק", "תמחק", "למחוק",
        "הסר", "שלח", "תשלח", "לשלוח",
        "הגדרות", "אפס",
    ]

    /// Whole two-word prefixes that are always disallowed.
    private static let disallowedTwoWordPhrases: Set<String> = [
        // English
        "change settings", "open settings", "clear history",
        // Hebrew
        "שנה הגדרות", "פתח הגדרות", "תפתח הגדרות", "נקה היסטוריה",
    ]

    private static let newTabPhrases: Set<String> = [
        // English
        "new tab",
        "open new tab",
        "open a new tab",
        "create new tab",
        "create a new tab",
        // Hebrew
        "לשונית חדשה",
        "טאב חדש",
        "כרטיסיה חדשה",
        "כרטיסייה חדשה",
        "פתח לשונית חדשה",
        "תפתח לשונית חדשה",
        "לפתוח לשונית חדשה",
        "פתח טאב חדש",
        "תפתח טאב חדש",
        "לפתוח טאב חדש",
        "פתח כרטיסיה חדשה",
        "תפתח כרטיסיה חדשה",
        "פתח כרטיסייה חדשה",
        "תפתח כרטיסייה חדשה",
    ]

    private static let explicitSpacePrefixes: [String] = [
        // English (longest first)
        "switch to the space ",
        "switch to space ",
        "switch space to ",
        "switch space ",
        "go to the space ",
        "go to space ",
        "open the space ",
        "open space ",
        "change to space ",
        "change space to ",
        "space ",
        // Hebrew (longest first)
        "תעבור לספייס ",
        "עבור לספייס ",
        "לעבור לספייס ",
        "תעבור למרחב ",
        "עבור למרחב ",
        "לעבור למרחב ",
        "תעבור לחלל ",
        "עבור לחלל ",
        "לעבור לחלל ",
        "החלף לספייס ",
        "החלף למרחב ",
        "תחליף לספייס ",
        "תחליף למרחב ",
        "תפתח ספייס ",
        "פתח ספייס ",
        "לפתוח ספייס ",
        "תפתח מרחב ",
        "פתח מרחב ",
        "לפתוח מרחב ",
        "ספייס ",
        "מרחב ",
    ]

    private static let trailingSpaceEnPrefixes: [String] = [
        "switch to the ",
        "switch to ",
        "go to the ",
        "go to ",
        "open the ",
        "open ",
    ]

    private static let openWebsitePrefixes: [String] = [
        // English (longest first)
        "open website ",
        "open the website ",
        "open site ",
        "open url ",
        "go to website ",
        "go to the website ",
        "go to site ",
        "navigate to ",
        "visit website ",
        "visit ",
        "switch to ",
        "open ",
        "go to ",
        // Hebrew (longest first)
        "תפתח את האתר ",
        "פתח את האתר ",
        "לפתוח את האתר ",
        "תפתח אתר ",
        "פתח אתר ",
        "לפתוח אתר ",
        "עבור לאתר ",
        "תעבור לאתר ",
        "תיכנס לאתר ",
        "כנס לאתר ",
        "היכנס לאתר ",
        "גלוש לאתר ",
        "תפתח את ",
        "פתח את ",
        "לפתוח את ",
        "תפתח ",
        "פתח ",
        "לפתוח ",
        "תעבור ל",
        "עבור ל",
        "לעבור ל",
        "תיכנס ל",
        "כנס ל",
        "היכנס ל",
        "גלוש ל",
    ]

    /// Natural space-switching phrases without the word "space"/"ספייס" (e.g. "switch to Work",
    /// "go to Work", "תעבור לעבודה"). Only tried AFTER website resolution finds nothing, and
    /// matched strictly with exact or word-start matching (no fuzzy matching).
    private static let naturalSpacePrefixes: [String] = [
        "switch to the ",
        "switch to ",
        "go to the ",
        "go to ",
        "תעבור ל",
        "עבור ל",
        "לעבור ל",
        "תחליף ל",
        "החלף ל",
    ]

    private static let politePrefixes: [String] = [
        "please ",
        "hey shaar ",
        "shaar ",
        "בבקשה ",
        "שער ",
    ]

    private static let wellKnownWebsites: [String: String] = [
        "google": "https://www.google.com",
        "גוגל": "https://www.google.com",
        "gmail": "https://mail.google.com",
        "גימייל": "https://mail.google.com",
        "github": "https://github.com",
        "גיטהאב": "https://github.com",
        "youtube": "https://www.youtube.com",
        "יוטיוב": "https://www.youtube.com",
        "wikipedia": "https://www.wikipedia.org",
        "ויקיפדיה": "https://www.wikipedia.org",
        "ynet": "https://www.ynet.co.il",
        "ויינט": "https://www.ynet.co.il",
        "ווינט": "https://www.ynet.co.il",
        "calcalist": "https://www.calcalist.co.il",
        "כלכליסט": "https://www.calcalist.co.il",
        "haaretz": "https://www.haaretz.co.il",
        "הארץ": "https://www.haaretz.co.il",
        "whatsapp": "https://web.whatsapp.com",
        "וואטסאפ": "https://web.whatsapp.com",
        "calendar": "https://calendar.google.com",
        "google calendar": "https://calendar.google.com",
        "יומן": "https://calendar.google.com",
        "drive": "https://drive.google.com",
        "google drive": "https://drive.google.com",
        "דרייב": "https://drive.google.com",
        "maps": "https://maps.google.com",
        "google maps": "https://maps.google.com",
        "מפות": "https://maps.google.com",
        "linkedin": "https://www.linkedin.com",
        "לינקדאין": "https://www.linkedin.com",
        "reddit": "https://www.reddit.com",
        "רדיט": "https://www.reddit.com",
        "twitter": "https://x.com",
        "טוויטר": "https://x.com",
        "chatgpt": "https://chatgpt.com",
        "צאט גיפיטי": "https://chatgpt.com",
        "claude": "https://claude.ai",
        "קלוד": "https://claude.ai",
        "linear": "https://linear.app",
        "ליניאר": "https://linear.app",
        "notion": "https://www.notion.so",
        "נושן": "https://www.notion.so",
        "slack": "https://app.slack.com",
        "סלאק": "https://app.slack.com",
        "figma": "https://www.figma.com",
        "פיגמה": "https://www.figma.com",
        "amazon": "https://www.amazon.com",
        "אמזון": "https://www.amazon.com",
        "apple": "https://www.apple.com",
        "אפל": "https://www.apple.com",
    ]

    /// Parses a raw transcript into a deterministic Shaar command or a clear rejection.
    static func parse(_ transcript: String) -> ShaarVoiceCommandParseResult {
        let understood = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !understood.isEmpty else {
            return .noMatch(understood: "")
        }

        let normalized = stripPolitePrefixes(normalize(understood))
        guard !normalized.isEmpty else {
            return .noMatch(understood: understood)
        }

        if isDisallowedCommand(normalized) {
            return .disallowed(understood: understood)
        }

        if newTabPhrases.contains(normalized) {
            return .command(.newTab)
        }

        if let spaceQuery = extractExplicitSpaceQuery(from: normalized) {
            return .command(.switchSpace(query: spaceQuery, allowFuzzy: true))
        }

        if let websiteTarget = extractWebsiteTarget(from: normalized),
            let resolvedURL = resolveWebsiteURL(from: websiteTarget)
        {
            return .command(.openURL(url: resolvedURL))
        }

        // Natural space-switching fallback (e.g. "switch to Work", "go to Work", "תעבור לעבודה")
        // after website lookup finds nothing: exact or word-start matches ONLY (no fuzzy).
        if let naturalSpaceQuery = extractNaturalSpaceQuery(from: normalized) {
            return .command(.switchSpace(query: naturalSpaceQuery, allowFuzzy: false))
        }

        return .noMatch(understood: understood)
    }

    /// Matches a Space query against Shaar's Spaces with strict exact-1-match semantics.
    static func matchSpace(
        query: String,
        in spaces: [ShaarLinkClient.SpaceInfo],
        allowFuzzy: Bool = true
    ) -> ShaarSpaceMatchResult {
        let normalizedQuery = normalizeForSpaceComparison(query)
        guard !normalizedQuery.isEmpty, !spaces.isEmpty else {
            return .noMatch
        }

        // Tier 1: exact normalized match on name or combined name + profile.
        let exactMatches = spaces.filter { space in
            let name = normalizeForSpaceComparison(space.name)
            let profile = normalizeForSpaceComparison(space.profileName)
            let nameProfile = "\(name) \(profile)".trimmingCharacters(in: .whitespaces)
            let profileName = "\(profile) \(name)".trimmingCharacters(in: .whitespaces)
            return normalizedQuery == name
                || normalizedQuery == nameProfile
                || normalizedQuery == profileName
        }
        if !exactMatches.isEmpty {
            return disambiguate(exactMatches)
        }

        // Tier 2: word-prefix match (only for queries >= 2 chars).
        if normalizedQuery.count >= 2 {
            let prefixMatches = spaces.filter { space in
                let name = normalizeForSpaceComparison(space.name)
                let combined = normalizeForSpaceComparison("\(space.name) \(space.profileName)")
                return name.hasPrefix(normalizedQuery)
                    || combined.hasPrefix(normalizedQuery)
                    || name.split(separator: " ").contains { $0.hasPrefix(normalizedQuery) }
            }
            if !prefixMatches.isEmpty {
                return disambiguate(prefixMatches)
            }
        }

        guard allowFuzzy else {
            return .noMatch
        }

        // Tier 3: bounded Levenshtein distance for unclear speech / ASR typos.
        let queryChars = Array(normalizedQuery)
        let maxAllowedDistance = maxFuzzyDistance(forLength: queryChars.count)
        guard maxAllowedDistance > 0 else {
            return .noMatch
        }

        var scored: [(space: ShaarLinkClient.SpaceInfo, distance: Int)] = []
        for space in spaces {
            let name = normalizeForSpaceComparison(space.name)
            let combined = normalizeForSpaceComparison("\(space.name) \(space.profileName)")
            let nameDistance = levenshteinDistance(queryChars, Array(name))
            let combinedDistance = levenshteinDistance(queryChars, Array(combined))
            let best = min(nameDistance, combinedDistance)
            if best <= maxAllowedDistance {
                scored.append((space, best))
            }
        }

        guard let minDistance = scored.map(\.distance).min() else {
            return .noMatch
        }

        // If another candidate is at the same distance (or within 1 edit for a fuzzy match),
        // treat as ambiguous rather than guessing.
        let closeMatches = scored.filter { $0.distance <= minDistance + 1 }.map(\.space)
        return disambiguate(closeMatches)
    }

    /// Resolves a website target (URL, domain, spoken dot domain, or curated site name)
    /// into a validated `http`/`https` URL string, or `nil` if invalid/unknown.
    static func resolveWebsiteURL(from rawTarget: String) -> String? {
        let trimmed = rawTarget
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: ".,!?;:\"'״׳"))
        guard !trimmed.isEmpty else { return nil }

        let lowered = trimmed.lowercased()

        // Reject explicit non-http(s) schemes immediately.
        if let schemeRange = lowered.range(of: "://") {
            let scheme = String(lowered[..<schemeRange.lowerBound])
            guard scheme == "http" || scheme == "https" else { return nil }
            return validatedHTTPURL(lowered)
        }
        if lowered.hasPrefix("javascript:") || lowered.hasPrefix("data:") || lowered.hasPrefix("file:")
            || lowered.hasPrefix("ftp:") || lowered.hasPrefix("mailto:")
        {
            return nil
        }

        // Check curated EN + HE well-known sites first (exact normalized match).
        let siteKey = normalizeForSiteLookup(lowered)
        if let mapped = wellKnownWebsites[siteKey] {
            return mapped
        }

        // Normalize spoken dots/slashes ("arcusis dot com" -> "arcusis.com").
        let spokenNormalized = normalizeSpokenURLTokens(lowered)
        if spokenNormalized.contains(".") && !spokenNormalized.contains(" ") {
            return validatedHTTPURL("https://\(spokenNormalized)")
        }

        return nil
    }

    // MARK: - Normalization & Helpers

    static func normalize(_ text: String) -> String {
        let withoutNiqqud = stripHebrewDiacritics(text)
        let trimmed = withoutNiqqud
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: ".,!?;:\"'״׳"))
        let collapsed = trimmed
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        return collapsed.lowercased()
    }

    private static func normalizeForSpaceComparison(_ text: String) -> String {
        let withoutNiqqud = stripHebrewDiacritics(text).lowercased()
        let cleanedScalars = withoutNiqqud.unicodeScalars.map { scalar -> UnicodeScalar in
            if CharacterSet.alphanumerics.contains(scalar) || CharacterSet.whitespaces.contains(scalar) {
                return scalar
            }
            return " "
        }
        return String(String.UnicodeScalarView(cleanedScalars))
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    private static func normalizeForSiteLookup(_ text: String) -> String {
        let withoutNiqqud = stripHebrewDiacritics(text)
        let cleaned = withoutNiqqud
            .replacingOccurrences(of: "׳", with: "'")
            .replacingOccurrences(of: "״", with: "\"")
            .replacingOccurrences(of: "'", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    private static func stripHebrewDiacritics(_ text: String) -> String {
        let filtered = text.unicodeScalars.filter { scalar in
            !(0x0591...0x05C7).contains(scalar.value)
        }
        return String(String.UnicodeScalarView(filtered))
    }

    private static func stripPolitePrefixes(_ normalized: String) -> String {
        var current = normalized
        var changed = true
        while changed {
            changed = false
            for prefix in politePrefixes where current.hasPrefix(prefix) {
                current = String(current.dropFirst(prefix.count))
                    .trimmingCharacters(in: .whitespaces)
                changed = true
            }
        }
        return current
    }

    /// Whole-word tokenized check so words that merely share a prefix (e.g. "closer", "sendgrid",
    /// "שלחן") are never falsely rejected.
    private static func isDisallowedCommand(_ normalized: String) -> Bool {
        let words = normalized.split(separator: " ").map(String.init)
        guard let first = words.first else { return false }
        if disallowedFirstWords.contains(first) {
            return true
        }
        if words.count >= 2 {
            let firstTwo = "\(first) \(words[1])"
            if disallowedTwoWordPhrases.contains(firstTwo) {
                return true
            }
        }
        return false
    }

    private static func extractExplicitSpaceQuery(from normalized: String) -> String? {
        for prefix in explicitSpacePrefixes where normalized.hasPrefix(prefix) {
            var remainder = String(normalized.dropFirst(prefix.count))
                .trimmingCharacters(in: .whitespaces)
            if remainder.hasSuffix(" space") {
                remainder = String(remainder.dropLast(" space".count))
                    .trimmingCharacters(in: .whitespaces)
            }
            return remainder.isEmpty ? nil : remainder
        }

        // Handle "switch to <X> space" / "go to <X> space"
        if normalized.hasSuffix(" space") {
            let withoutSuffix = String(normalized.dropLast(" space".count))
                .trimmingCharacters(in: .whitespaces)
            for prefix in trailingSpaceEnPrefixes where withoutSuffix.hasPrefix(prefix) {
                let target = String(withoutSuffix.dropFirst(prefix.count))
                    .trimmingCharacters(in: .whitespaces)
                return target.isEmpty ? nil : target
            }
        }

        return nil
    }

    private static func extractWebsiteTarget(from normalized: String) -> String? {
        for prefix in openWebsitePrefixes where normalized.hasPrefix(prefix) {
            let remainder = String(normalized.dropFirst(prefix.count))
                .trimmingCharacters(in: .whitespaces)
            return remainder.isEmpty ? nil : remainder
        }
        return nil
    }

    private static func extractNaturalSpaceQuery(from normalized: String) -> String? {
        for prefix in naturalSpacePrefixes where normalized.hasPrefix(prefix) {
            let remainder = String(normalized.dropFirst(prefix.count))
                .trimmingCharacters(in: .whitespaces)
            return remainder.isEmpty ? nil : remainder
        }
        return nil
    }

    private static func normalizeSpokenURLTokens(_ text: String) -> String {
        var result = text
        result = result.replacingOccurrences(of: " dot ", with: ".")
        result = result.replacingOccurrences(of: " נקודה ", with: ".")
        result = result.replacingOccurrences(of: " slash ", with: "/")
        result = result.replacingOccurrences(of: " סלאש ", with: "/")
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func validatedHTTPURL(_ candidate: String) -> String? {
        guard let components = URLComponents(string: candidate),
            let scheme = components.scheme?.lowercased(),
            scheme == "http" || scheme == "https",
            let host = components.host,
            !host.isEmpty
        else {
            return nil
        }

        let labels = host.split(separator: ".")
        guard labels.count >= 2,
            labels.allSatisfy({ !$0.isEmpty && !$0.hasPrefix("-") && !$0.hasSuffix("-") }),
            let tld = labels.last,
            tld.count >= 2
        else {
            return nil
        }

        return components.url?.absoluteString
    }

    private static func disambiguate(_ matches: [ShaarLinkClient.SpaceInfo]) -> ShaarSpaceMatchResult {
        switch matches.count {
        case 0: return .noMatch
        case 1: return .matched(matches[0])
        default: return .ambiguous(matches)
        }
    }

    private static func maxFuzzyDistance(forLength length: Int) -> Int {
        if length < 3 { return 0 }
        if length <= 5 { return 1 }
        return 2
    }

    static func levenshteinDistance(_ lhs: [Character], _ rhs: [Character]) -> Int {
        if lhs.isEmpty { return rhs.count }
        if rhs.isEmpty { return lhs.count }

        var previous = Array(0...rhs.count)
        var current = Array(repeating: 0, count: rhs.count + 1)

        for i in 1...lhs.count {
            current[0] = i
            for j in 1...rhs.count {
                let cost = lhs[i - 1] == rhs[j - 1] ? 0 : 1
                current[j] = min(
                    previous[j] + 1,
                    current[j - 1] + 1,
                    previous[j - 1] + cost
                )
            }
            swap(&previous, &current)
        }
        return previous[rhs.count]
    }
}
