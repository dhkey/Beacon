// Writes the names and symbols of every currency in every language that macOS knows. The app only looks them up,
// because macOS never frees what it loads to list them. Run it from the root of the repository:
//
//   xcrun swiftc -parse-as-library scripts/update-currency-names.swift \
//     Beacon/Features/Calculator/{Calculator,CurrencyNames,CurrencyNameTable}.swift \
//     -o "$TMPDIR/update-currency-names" && "$TMPDIR/update-currency-names"

import Foundation

@main
struct CurrencyNamesUpdate {
    private var phrases: [String: CurrencyNameTable.Weights] = [:]
    private var words: [String: CurrencyNameTable.Weights] = [:]

    static func main() throws {
        var update = CurrencyNamesUpdate()
        update.addNames()
        update.addRegionalSymbols()

        let folder = URL(filePath: "Beacon/Features/Calculator", directoryHint: .isDirectory)
        try CurrencyNameTable.lines(for: update.phrases).write(to: folder.appending(path: "CurrencyPhrases.txt"))
        try CurrencyNameTable.lines(for: update.words).write(to: folder.appending(path: "CurrencyWords.txt"))
    }

    private mutating func addNames() {
        let languages = Set(Locale.availableIdentifiers.compactMap {
            Locale(identifier: $0).language.languageCode?.identifier
        })
        for language in languages {
            let locale = Locale(identifier: language)
            for code in Locale.commonISOCurrencyCodes {
                guard let name = locale.localizedString(forCurrencyCode: code) else { continue }
                let phrase = CurrencyNames.normalized(name)
                if !phrase.isEmpty, !isCode(phrase, code) {
                    phrases[phrase, default: [:]][code, default: 0] += 1
                }
                for word in Set(CurrencyNames.words(in: phrase)) {
                    words[word, default: [:]][code, default: 0] += 1
                }
            }
        }
    }

    private mutating func addRegionalSymbols() {
        for identifier in Locale.availableIdentifiers {
            let locale = Locale(identifier: identifier)
            guard let code = locale.currency?.identifier,
                  let symbol = locale.currencySymbol.flatMap(CurrencyNames.normalizedSymbol),
                  !isCode(symbol, code), phrases[symbol]?[code] == nil else { continue }
            phrases[symbol, default: [:]][code] = 1
        }
    }

    /// The app adds the codes itself.
    private func isCode(_ phrase: String, _ code: String) -> Bool {
        phrase == CurrencyNames.normalized(code)
    }
}
