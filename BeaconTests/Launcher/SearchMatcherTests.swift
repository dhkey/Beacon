import Foundation
import Testing
@testable import Beacon

struct SearchMatcherTests {
    @Test func normalizationIgnoresCaseWhitespaceAndDiacritics() {
        #expect(SearchMatcher.normalized("  ČalCulator  ") == "calculator")
    }

    @Test(arguments: [
        ("notes", "Notes", SearchMatch.Kind.exact),
        ("not", "Notes", .prefix),
        ("code", "Visual Studio Code", .wordStart),
        ("studio code", "Visual Studio Code", .wordStart),
        ("vsc", "Visual Studio Code", .wordStart),
        ("vs", "Visual Studio Code", .wordStart),
        ("ddg", "DuckDuckGo", .wordStart),
        ("term", "iTerm", .wordStart),
        ("beta", "T3 Code (Beta)", .wordStart),
        ("ecran", "Capture d’Écran", .wordStart),
        ("code", "Xcode", .substring),
        ("code visual", "Visual Studio Code", .words),
        ("sset", "System Settings", .scatteredLetters)
    ])
    func titleMatchHasTheBestKindThatApplies(query: String, title: String, kind: SearchMatch.Kind) {
        #expect(SearchMatcher.match(query: query, title: title)?.kind == kind)
    }

    @Test func scatteredLettersMustBeInOrderAndInTheTitle() {
        #expect(SearchMatcher.match(query: "zzz", title: "System Settings") == nil)
        #expect(SearchMatcher.match(query: "tess", title: "Set") == nil)
        #expect(SearchMatcher.match(query: "vsc", title: "VPN Proxy Master", subtitle: "Application") == nil)
    }

    @Test func subtitleMatchesWordsButNotScatteredLetters() {
        let subtitle = "Find and copy text you copied before"
        #expect(SearchMatcher.match(query: "copy", title: "Clipboard History", subtitle: subtitle)?.kind == .words)
        #expect(
            SearchMatcher.match(query: "history text", title: "Clipboard History", subtitle: subtitle)?.kind == .words)
        #expect(SearchMatcher.match(query: "fcb", title: "Clipboard History", subtitle: subtitle) == nil)
    }

    @Test func betterKindOfMatchWinsWhateverTheCloseness() {
        #expect(SearchMatch(kind: .prefix, closeness: -100) > SearchMatch(kind: .wordStart, closeness: 0))
        #expect(SearchMatch(kind: .words) > SearchMatch(kind: .scatteredLetters, closeness: 500))
        #expect(SearchMatch(kind: .prefix, closeness: -4) > SearchMatch(kind: .prefix, closeness: -5))
    }

    @Test(arguments: [
        ("code", ["Visual Studio Code", "Xcode"]),
        ("vsc", ["Visual Studio Code"]),
        ("cat", ["Podcasts"]),
        ("c", ["Calendar", "Visual Studio Code", "Xcode", "Podcasts", "Quick Notes"]),
        ("notes", ["Notes", "Notes Exporter", "Quick Notes"]),
        (
            "s",
            [
                "System Settings", "Visual Studio Code", "Notes", "Notes Exporter", "Podcasts", "Quick Notes",
                "VPN Proxy Master"
            ]
        )
    ])
    @MainActor func applicationsAreRankedByTheirNames(query: String, expected: [String]) {
        let applications = [
            "Calendar", "Notes", "Notes Exporter", "Podcasts", "Quick Notes", "System Settings",
            "Visual Studio Code", "VPN Proxy Master", "Xcode"
        ].map(Self.application)
        #expect(SearchMatcher.bestMatches(in: applications, for: query).map(\.title) == expected)
    }

    @Test @MainActor func tiesAreAlphabeticalOrKeepTheOriginalOrder() {
        let applications = ["System Settings", "Beacon Settings"].map(Self.application)
        #expect(
            SearchMatcher.bestMatches(in: applications, for: "set").map(\.title)
                == ["Beacon Settings", "System Settings"])
        #expect(SearchMatcher.filtered(applications, by: "set") == applications)
        #expect(SearchMatcher.filtered(applications, by: "") == applications)
    }

    @Test(arguments: ["ntktuhfv", "еудупкфь", "телеграм", "NTKTUHFV", "Телеграм"])
    @MainActor func otherReadingsOfTheQueryFindTheTitle(query: String) {
        let applications = ["Calendar", "Telegram", "Notes"].map(Self.application)
        #expect(SearchMatcher.bestMatches(in: applications, for: query).map(\.title) == ["Telegram"])
        #expect(SearchMatcher.filtered(applications, by: query).map(\.title) == ["Telegram"])
    }

    @Test @MainActor func latinKeysFindACyrillicTitle() {
        let applications = ["Calendar", "Мой Текст"].map(Self.application)
        #expect(SearchMatcher.bestMatches(in: applications, for: "ntrcn").map(\.title) == ["Мой Текст"])
    }

    @Test func alternativesMatchOnlyTheStartOfTheTitleOrItsWords() {
        #expect(alternativeMatch("code", title: "Code")?.alternativeKind == .exact)
        #expect(alternativeMatch("code", title: "Code Runner")?.alternativeKind == .prefix)
        #expect(alternativeMatch("code", title: "Visual Studio Code")?.alternativeKind == .wordStart)
        #expect(alternativeMatch("vsc", title: "Visual Studio Code")?.alternativeKind == .wordStart)
        #expect(alternativeMatch("code", title: "Xcode") == nil)
        #expect(alternativeMatch("copy", title: "Clipboard History", subtitle: "Find and copy text") == nil)
        #expect(alternativeMatch("sset", title: "System Settings") == nil)
    }

    @Test func alternativesRankBetweenWordsAndScatteredLetters() {
        let exact = SearchMatch(kind: .alternative, alternativeKind: .exact)
        let prefix = SearchMatch(kind: .alternative, alternativeKind: .prefix, closeness: -100)
        let wordStart = SearchMatch(kind: .alternative, alternativeKind: .wordStart)
        #expect(SearchMatch(kind: .words) > exact)
        #expect(exact > prefix)
        #expect(prefix > wordStart)
        #expect(wordStart > SearchMatch(kind: .scatteredLetters, closeness: 500))
    }

    @Test func directMatchWinsUnlessItsLettersAreScattered() {
        #expect(SearchMatcher.match(query: "code", alternatives: ["xcode"], title: "Xcode")?.kind == .substring)
        #expect(
            SearchMatcher.match(query: "sset", alternatives: ["system"], title: "System Settings")?.kind
                == .alternative)
        #expect(
            SearchMatcher.match(query: "sset", alternatives: ["other"], title: "System Settings")?.kind
                == .scatteredLetters)
    }

    @Test(arguments: [
        ("хром", "Google Chrome"), ("гугл хром", "Google Chrome"), ("слак", "Slack"), ("дискорд", "Discord"),
        ("калькулятор", "Calculator"), ("спотифай", "Spotify"), ("файрфокс", "Firefox"), ("ютуб", "YouTube"),
        ("ватсап", "WhatsApp"), ("вотсап", "WhatsApp"), ("докер", "Docker"), ("ноушен", "Notion"),
        ("фотошоп", "Photoshop"), ("аутлук", "Microsoft Outlook"), ("тимс", "Microsoft Teams"),
        ("фейстайм", "FaceTime"), ("клод", "Claude"), ("джемини", "Gemini"), ("чат", "ChatGPT"), ("зум", "Zoom"),
        ("айтерм", "iTerm"), ("рейкаст", "Raycast"), ("сафари", "Safari"), ("хро", "Google Chrome"),
        ("диск", "Discord"), ("споти", "Spotify"), ("[hjv", "Google Chrome"), ("ckfr", "Slack"),
        ("lbcrjhl", "Discord")
    ])
    @MainActor func cyrillicQueryFindsTheNameThatSoundsLikeIt(query: String, title: String) {
        #expect(SearchMatcher.bestMatches(in: Self.realisticApplications, for: query).map(\.title) == [title])
    }

    @Test(arguments: [
        ("дайректори", "Directory Utility"), ("вайршарк", "Wireshark"), ("клипхаб", "ClipHub"),
        ("гитхаб", "GitHub Desktop"), ("имейл", "E-mail"), ("pokémon гоу", "Pokémon GO")
    ])
    func phoneticKeysFollowTheSpellingOfTheTitle(query: String, title: String) {
        #expect(phoneticMatch(query, title: title) != nil)
    }

    @Test(arguments: ["привет", "погода", "спасибо", "перевод", "ghbdtn", "gjujlf"])
    @MainActor func unrelatedCyrillicWordFindsNothing(query: String) {
        #expect(SearchMatcher.bestMatches(in: Self.realisticApplications, for: query).isEmpty)
    }

    @Test(arguments: [
        "vsc", "code", "notes", "set", "mail", "cat", "chrome", "krom", "diskord", "slak", "music", "calendar",
        "system settings", "term", "photo"
    ])
    @MainActor func phoneticsDoNotChangeTheMatchesOfALatinQuery(query: String) {
        let phoneticKeys = QueryAlternatives.phoneticKeys(for: query)
        let alternatives = QueryAlternatives.alternatives(for: query)
        for title in Self.realisticApplications.map(\.title) {
            #expect(
                SearchMatcher.match(query: query, alternatives: alternatives, phoneticKeys: phoneticKeys, title: title)
                    == SearchMatcher.match(query: query, alternatives: alternatives, title: title))
        }
    }

    @Test func phoneticKeysMatchOnlyTheStartOfTheTitleOrItsWords() {
        #expect(phoneticMatch("код", title: "Code")?.alternativeKind == .exact)
        #expect(phoneticMatch("код", title: "Code Runner")?.alternativeKind == .prefix)
        #expect(phoneticMatch("код", title: "Visual Studio Code")?.alternativeKind == .wordStart)
        #expect(phoneticMatch("код", title: "Xcode") == nil)
        #expect(phoneticMatch("апп", title: "WhatsApp Pro") == nil)
    }

    @Test func phoneticMatchesRankBetweenAlternativesAndScatteredLetters() {
        let exact = SearchMatch(kind: .phonetic, alternativeKind: .exact)
        let prefix = SearchMatch(kind: .phonetic, alternativeKind: .prefix, closeness: -100)
        let wordStart = SearchMatch(kind: .phonetic, alternativeKind: .wordStart)
        #expect(SearchMatch(kind: .alternative, alternativeKind: .wordStart, closeness: -100) > exact)
        #expect(exact > prefix)
        #expect(prefix > wordStart)
        #expect(wordStart > SearchMatch(kind: .scatteredLetters, closeness: 500))
    }

    @Test func phoneticMatchIsUsedOnlyWithoutABetterOne() {
        let keys = QueryAlternatives.phoneticKeys(for: "код")
        func kind(query: String, alternatives: [String] = []) -> SearchMatch.Kind? {
            SearchMatcher.match(query: query, alternatives: alternatives, phoneticKeys: keys, title: "Code Runner")?
                .kind
        }
        #expect(kind(query: "ode") == .substring)
        #expect(kind(query: "###", alternatives: ["runner"]) == .alternative)
        #expect(kind(query: "cdr") == .phonetic)
    }

    @Test @MainActor func blankQueryFiltersNothing() {
        let applications = ["System Settings", "Beacon Settings"].map(Self.application)
        #expect(SearchMatcher.filtered(applications, by: " \n") == applications)
    }

    private func alternativeMatch(_ alternative: String, title: String, subtitle: String = "") -> SearchMatch? {
        SearchMatcher.match(query: "###", alternatives: [alternative], title: title, subtitle: subtitle)
    }

    private func phoneticMatch(_ query: String, title: String) -> SearchMatch? {
        SearchMatcher.match(query: "###", phoneticKeys: QueryAlternatives.phoneticKeys(for: query), title: title)
    }

    @MainActor private static let realisticApplications = [
        "App Store", "Calculator", "Calendar", "ChatGPT", "Claude", "Discord", "Docker", "FaceTime", "Firefox",
        "Gemini", "Google Chrome", "iTerm", "Mail", "Microsoft Outlook", "Microsoft Teams", "Music", "Notes", "Notion",
        "Photoshop", "Podcasts", "Raycast", "Safari", "Slack", "Spotify", "System Settings", "Telegram",
        "Visual Studio Code", "WhatsApp", "Xcode", "YouTube", "Zoom"
    ].map(application)

    @MainActor private static func application(named name: String) -> LauncherResult {
        let url = URL(filePath: "/Applications/\(name).app")
        return .application(IndexedApplication(InstalledApplication(url: url), icon: nil))
    }
}
