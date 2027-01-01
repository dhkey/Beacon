import Foundation

nonisolated struct SearchMatch: Comparable {
    /// From the worst to the best.
    enum Kind: Int {
        case scatteredLetters
        case phonetic
        case alternative
        case words
        case substring
        /// A word of the title starts with the query, or the query is the first letters of the title's words.
        case wordStart
        case prefix
        case exact
    }

    let kind: Kind
    var alternativeKind: Kind?
    var closeness = 0

    static func < (lhs: SearchMatch, rhs: SearchMatch) -> Bool {
        lhs.rank < rhs.rank
    }

    private var rank: (Int, Int, Int) {
        (kind.rawValue, alternativeKind?.rawValue ?? 0, closeness)
    }
}

nonisolated enum SearchMatcher {
    private static let scatteredLetterCloseness = 5
    private static let adjacentLetterCloseness = 16

    static func normalized(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
    }

    /// For long texts and names, because fuzzy matching would accept almost any of them.
    static func containsEveryWord(of query: String, in text: String) -> Bool {
        query.split(whereSeparator: \.isWhitespace).allSatisfy { text.localizedStandardContains($0) }
    }

    static func match(
        query: String,
        alternatives: [String] = [],
        phoneticKeys: [PhoneticKey] = [],
        title: String,
        subtitle: String = ""
    ) -> SearchMatch? {
        let title = SearchableTitle(title)
        let directMatch = directMatch(query: query, title: title, subtitle: subtitle)
        if let directMatch, directMatch.kind != .scatteredLetters { return directMatch }

        if let match = alternatives.compactMap({ leadingMatch(query: $0, title: title) }).max() {
            return SearchMatch(kind: .alternative, alternativeKind: match.kind, closeness: match.closeness)
        }
        return phoneticMatch(queryKeys: phoneticKeys, title: title) ?? directMatch
    }

    private static func directMatch(query: String, title: SearchableTitle, subtitle: String) -> SearchMatch? {
        if let match = leadingMatch(query: query, title: title) { return match }
        if let range = title.normalized.range(of: query) {
            let position = title.normalized.distance(from: title.normalized.startIndex, to: range.lowerBound)
            return SearchMatch(kind: .substring, closeness: -position)
        }

        let normalizedSubtitle = normalized(subtitle)
        if query.split(whereSeparator: \.isWhitespace).allSatisfy({
            title.normalized.contains($0) || normalizedSubtitle.contains($0)
        }) {
            return SearchMatch(kind: .words)
        }
        return scatteredLettersCloseness(of: query, in: title.normalized)
            .map { SearchMatch(kind: .scatteredLetters, closeness: $0) }
    }

    private static func leadingMatch(query: String, title: SearchableTitle) -> SearchMatch? {
        if title.normalized == query { return SearchMatch(kind: .exact) }
        if title.normalized.hasPrefix(query) {
            return SearchMatch(kind: .prefix, closeness: -title.normalized.count)
        }
        if title.initials.hasPrefix(query) { return SearchMatch(kind: .wordStart) }
        return title.textsFromWordStarts.firstIndex { $0.hasPrefix(query) }
            .map { SearchMatch(kind: .wordStart, closeness: -$0) }
    }

    private static func phoneticMatch(queryKeys: [PhoneticKey], title: SearchableTitle) -> SearchMatch? {
        guard !queryKeys.isEmpty else { return nil }
        let titleKey = title.phoneticKey
        return queryKeys.compactMap { queryKey in
            if titleKey.sounds == queryKey.sounds {
                return SearchMatch(kind: .phonetic, alternativeKind: .exact)
            }
            if titleKey.hasPrefix(queryKey) {
                return SearchMatch(kind: .phonetic, alternativeKind: .prefix, closeness: -titleKey.sounds.count)
            }
            return titleKey.firstWord(startingWith: queryKey)
                .map { SearchMatch(kind: .phonetic, alternativeKind: .wordStart, closeness: -$0) }
        }
        .max()
    }

    private static func scatteredLettersCloseness(of query: String, in title: String) -> Int? {
        var queryIndex = query.startIndex
        var closeness = 0
        var lastMatch: String.Index?
        for index in title.indices where queryIndex < query.endIndex {
            if title[index] == query[queryIndex] {
                let isAdjacent = lastMatch.map { title.index(after: $0) == index } ?? false
                closeness += isAdjacent ? adjacentLetterCloseness : scatteredLetterCloseness
                lastMatch = index
                query.formIndex(after: &queryIndex)
            }
        }
        return queryIndex == query.endIndex ? closeness : nil
    }
}

private nonisolated struct SearchableTitle {
    let normalized: String
    let initials: String
    let textsFromWordStarts: [String]

    init(_ title: String) {
        let wordStarts = Self.wordStarts(in: title)
        normalized = SearchMatcher.normalized(title)
        initials = SearchMatcher.normalized(String(wordStarts.map { title[$0] }))
        textsFromWordStarts = wordStarts.map { SearchMatcher.normalized(String(title[$0...])) }
    }

    var phoneticKey: PhoneticKey {
        let followingTexts = textsFromWordStarts.dropFirst() + [""]
        return PhoneticKey(
            words: zip(textsFromWordStarts, followingTexts).map { $0.utf8.dropLast($1.utf8.count) })
    }

    private static func wordStarts(in title: String) -> [String.Index] {
        var previous: Character?
        return title.indices.filter { index in
            let character = title[index]
            defer { previous = character }
            guard character.isLetter || character.isNumber else { return false }
            guard let previous, previous.isLetter || previous.isNumber else { return true }
            return character.isUppercase && !previous.isUppercase
        }
    }
}

extension SearchMatcher {
    private typealias RankedResult = (index: Int, result: LauncherResult, match: SearchMatch)

    @MainActor static func bestMatches(in results: [LauncherResult], for query: String) -> [LauncherResult] {
        matches(in: results, for: query)
            .sorted { lhs, rhs in
                lhs.match == rhs.match
                    ? lhs.result.title.localizedStandardCompare(rhs.result.title) == .orderedAscending
                    : lhs.match > rhs.match
            }
            .map(\.result)
    }

    @MainActor static func filtered(_ results: [LauncherResult], by query: String) -> [LauncherResult] {
        guard !normalized(query).isEmpty else { return results }
        return matches(in: results, for: query)
            .sorted { $0.match == $1.match ? $0.index < $1.index : $0.match > $1.match }
            .map(\.result)
    }

    @MainActor private static func matches(in results: [LauncherResult], for query: String) -> [RankedResult] {
        let normalizedQuery = normalized(query)
        let alternatives = QueryAlternatives.alternatives(for: query)
        let phoneticKeys = QueryAlternatives.phoneticKeys(for: query)
        return results.enumerated().compactMap { index, result in
            match(
                query: normalizedQuery,
                alternatives: alternatives,
                phoneticKeys: phoneticKeys,
                title: result.title,
                subtitle: result.searchableSubtitle
            )
            .map { (index, result, $0) }
        }
    }
}
