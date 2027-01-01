/// A rough outline of how Latin text sounds, equal for an English name and its transliterated pronunciation.
nonisolated struct PhoneticKey: Equatable {
    private static let vowel = UInt8(ascii: "*")

    /// The first rule that fits wins, so longer spellings come first. `S` is the sound of "sh".
    private static let rules: [(spelling: String, sounds: String)] = [
        ("tion", "S*n"), ("dzh", "g"), ("fire", "f*r"), ("wire", "v*r"),
        ("zh", "g"), ("dg", "g"), ("sh", "S"), ("ch", "h"), ("kh", "h"), ("wh", "v"), ("ph", "f"),
        ("ck", "k"), ("qu", "kv"),
        ("j", "g"), ("c", "k"), ("q", "k"), ("x", "ks"), ("w", "v"), ("z", "s"),
        ("a", "*"), ("e", "*"), ("i", "*"), ("o", "*"), ("u", "*"), ("y", "*")
    ]
    private static let rulesByFirstLetter = Dictionary(
        grouping: rules.map { (spelling: Array($0.spelling.utf8), sounds: Array($0.sounds.utf8)) },
        by: { $0.spelling[0] }
    )

    private(set) var sounds: [UInt8] = []
    private(set) var wordStarts: [Int] = []

    var consonantCount: Int {
        sounds.count { $0 != Self.vowel && !Self.isDigit($0) }
    }

    /// Expects words that `SearchMatcher.normalized` has already folded.
    init(words: [some Collection<UInt8>]) {
        for word in words {
            append(Array(word))
        }
    }

    func hasPrefix(_ other: PhoneticKey) -> Bool {
        sounds.starts(with: other.sounds)
    }

    func firstWord(startingWith other: PhoneticKey) -> Int? {
        wordStarts.firstIndex { sounds[$0...].starts(with: other.sounds) }
    }

    private mutating func append(_ word: [UInt8]) {
        var wordStart: Int?
        var index = 0
        while index < word.count {
            let (sounds, length) = Self.sounds(in: word, at: index)
            for sound in sounds {
                if self.sounds.last != sound { self.sounds.append(sound) }
                wordStart = wordStart ?? self.sounds.count - 1
            }
            index += length
        }
        if let wordStart { wordStarts.append(wordStart) }
    }

    private static func sounds(in word: [UInt8], at index: Int) -> (sounds: [UInt8], length: Int) {
        let letter = word[index]
        guard isLetter(letter) else { return (isDigit(letter) ? [letter] : [], 1) }

        let next = index + 1 < word.count ? word[index + 1] : nil
        if index > 0, letter == UInt8(ascii: "e"), !(next.map(isLetter) ?? false) { return ([], 1) }
        if letter == UInt8(ascii: "c"), let next, "eiy".utf8.contains(next) { return ([UInt8(ascii: "s")], 1) }

        let rule = rulesByFirstLetter[letter]?.first { word[index...].starts(with: $0.spelling) }
        return rule.map { ($0.sounds, $0.spelling.count) } ?? ([letter], 1)
    }

    private static func isLetter(_ byte: UInt8) -> Bool {
        (UInt8(ascii: "a")...UInt8(ascii: "z")).contains(byte)
    }

    private static func isDigit(_ byte: UInt8) -> Bool {
        (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte)
    }
}
