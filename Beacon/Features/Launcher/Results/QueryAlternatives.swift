import Foundation

nonisolated enum QueryAlternatives {
    private static let minimumLength = 3

    private static let latinKeys = #"`qwertyuiop[]asdfghjkl;'zxcvbnm,.\~{}:"<>"#
    private static let russianLetters = letters(onKeys: #"ёйцукенгшщзхъфывапролджэячсмитьбю\ёхъжэбю"#)
    private static let ukrainianLetters = letters(onKeys: #"ёйцукенгшщзхїфівапролджєячсмитьбюґёхїжєбю"#)

    private static let keysOfLetters = Dictionary(
        (Array(russianLetters) + Array(ukrainianLetters))
            .filter { !shiftedKeys.contains($0.key) }
            .map { ($0.value, $0.key) },
        uniquingKeysWith: { first, _ in first }
    )
    private static let shiftedKeys: Set<Character> = ["~", "{", "}", ":", "\"", "<", ">"]

    private static let transliterations: [Character: String] = [
        "а": "a", "б": "b", "в": "v", "г": "g", "ґ": "g", "д": "d", "е": "e", "ё": "e", "є": "e", "ж": "zh",
        "з": "z", "и": "i", "і": "i", "ї": "i", "й": "y", "к": "k", "л": "l", "м": "m", "н": "n", "о": "o",
        "п": "p", "р": "r", "с": "s", "т": "t", "у": "u", "ф": "f", "х": "h", "ц": "ts", "ч": "ch", "ш": "sh",
        "щ": "shch", "ъ": "", "ы": "y", "ь": "", "э": "e", "ю": "yu", "я": "ya"
    ]

    /// Takes the query as it was typed, because normalizing it turns й, ё, and ї into the letters of other keys.
    static func alternatives(for query: String) -> [String] {
        let normalizedQuery = SearchMatcher.normalized(query)
        guard normalizedQuery.count >= minimumLength else { return [] }

        let typed = query.lowercased()
        let cyrillic = [typed, replacing(typed, with: russianLetters), replacing(typed, with: ukrainianLetters)]
        let readings = cyrillic + cyrillic.map(transliterated) + [replacing(typed, with: keysOfLetters)]

        return readings.map(SearchMatcher.normalized).reduce(into: []) { alternatives, reading in
            guard reading.count >= minimumLength, reading != normalizedQuery, !alternatives.contains(reading)
            else { return }
            alternatives.append(reading)
        }
    }

    private static func letters(onKeys letters: String) -> [Character: Character] {
        Dictionary(uniqueKeysWithValues: zip(latinKeys, letters))
    }

    private static func replacing(_ text: String, with replacements: [Character: Character]) -> String {
        String(text.map { replacements[$0] ?? $0 })
    }

    private static func transliterated(_ text: String) -> String {
        text.map { transliterations[$0] ?? String($0) }.joined()
    }
}
