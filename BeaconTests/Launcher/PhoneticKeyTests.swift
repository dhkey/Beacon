import Testing
@testable import Beacon

struct PhoneticKeyTests {
    @Test(arguments: [
        ("chrome", "hr*m"), ("hrom", "hr*m"), ("dzhemini", "g*m*n*"), ("widget", "v*g*t"), ("journal", "g*rn*l"),
        ("zhurnal", "g*rn*l"), ("notion", "n*S*n"), ("shortcuts", "S*rtk*ts"), ("whats", "v*ts"), ("phone", "f*n"),
        ("quick", "kv*k"), ("slack", "sl*k"), ("excel", "*ks*l"), ("face", "f*s"), ("firefox", "f*rf*ks"),
        ("zoom", "s*m"), ("apple", "*pl"), ("1password", "1p*sv*rd"), ("(beta)", "b*t*"), ("", "")
    ])
    func wordIsReducedToItsSounds(word: String, sounds: String) {
        #expect(text(key(word)) == sounds)
    }

    @Test func wordsAreJoinedAndEqualSoundsCollapse() {
        let key = key("whats", "app", "", "pro")
        #expect(text(key) == "v*ts*pr*")
        #expect(key.wordStarts == [0, 4, 5])
    }

    @Test func digitsAreNotConsonants() {
        #expect(key("code", "2026").consonantCount == 2)
    }

    private func key(_ words: String...) -> PhoneticKey {
        PhoneticKey(words: words.map(\.utf8))
    }

    private func text(_ key: PhoneticKey) -> String {
        String(decoding: key.sounds, as: UTF8.self)
    }
}
