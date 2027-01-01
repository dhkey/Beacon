import Foundation
import Testing
@testable import Beacon

struct QueryAlternativesTests {
    @Test(arguments: [
        ("ntktuhfv", "телеграм"),
        ("ntktuhfv", "telegram"),
        ("NTKTUHFV", "telegram"),
        ("еудупкфь", "telegram"),
        ("ЕУДУПКФЬ", "telegram"),
        ("телеграм", "telegram"),
        ("телеграм.", "telegram."),
        (".ne,", "ютуб"),
        (".ne,", "yutub"),
        ("<kjryjn", "блокнот"),
        ("vjq ntrcn 2", "мой текст 2"),
        ("vjq ntrcn 2", "moy tekst 2"),
        ("`krf", "elka"),
        ("dsgecr", "vypusk"),
        ("dsltj", "відео"),
        ("];fr", "їжак"),
        ("'rhfy", "экран"),
        ("'rhfy", "єкран"),
        ("йгшсл", "quick"),
        ("ыуеештпы", "settings"),
        ("іуеештпі", "settings"),
        ("щётка", "shchetka"),
        ("объект", "obekt"),
        ("ґанок", "ganok"),
        ("їжак", "izhak")
    ])
    func queryHasTheReading(query: String, reading: String) {
        #expect(QueryAlternatives.alternatives(for: query).contains(SearchMatcher.normalized(reading)))
    }

    @Test(arguments: ["й", "ё", "ї"])
    func lettersWithDiacriticsKeepTheirOwnKeys(letter: String) {
        let keys = ["й": "q", "ё": "`", "ї": "]"]
        #expect(QueryAlternatives.alternatives(for: "фыв" + letter).contains("asd" + keys[letter]!))
        #expect(
            QueryAlternatives.alternatives(for: "фыв" + letter.decomposedStringWithCanonicalMapping)
                .contains("asd" + keys[letter]!))
    }

    @Test(arguments: ["ntktuhfv", "еудупкфь", "ютуб", ".ne,"])
    func readingsAreDistinctAndExcludeTheQuery(query: String) {
        let alternatives = QueryAlternatives.alternatives(for: query)
        #expect(Set(alternatives).count == alternatives.count)
        #expect(!alternatives.contains(query))
    }

    @Test(arguments: ["", "nt", "те", "  nt  ", "123"])
    func shortOrUnconvertibleQueryHasNoAlternatives(query: String) {
        #expect(QueryAlternatives.alternatives(for: query).isEmpty)
    }

    @Test func readingsThatBecomeTooShortAreDropped() {
        #expect(QueryAlternatives.alternatives(for: "ььь") == ["mmm"])
    }

    @Test(arguments: [("чат", 1), ("дом", 1), ("аня", 0), ("ая", 0), ("[hjv", 1), ("pev", 0), ("123", 0), ("  xf ", 0)])
    func onlyReadingsWithEnoughConsonantsHavePhoneticKeys(query: String, count: Int) {
        #expect(QueryAlternatives.phoneticKeys(for: query).count == count)
    }

    @Test func latinQueryHasThePhoneticKeysOfItsCyrillicReadingsOnly() {
        #expect(QueryAlternatives.phoneticKeys(for: "lbcrjhl") == QueryAlternatives.phoneticKeys(for: "дискорд"))
        #expect(!QueryAlternatives.phoneticKeys(for: "diskord").contains(PhoneticKey(words: ["diskord".utf8])))
    }
}
