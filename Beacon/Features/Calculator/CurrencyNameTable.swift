import Foundation

/// Finds names in a sorted file that stays mapped, so the names of every language take no memory of their own.
/// `scripts/update-currency-names.swift` writes the files.
nonisolated struct CurrencyNameTable: Sendable {
    typealias Weights = [String: Int]

    private static let separator = UInt8(ascii: "\t")
    private static let newline = UInt8(ascii: "\n")
    private static let codeLength = 3

    private let lines: Data

    init(resource: String) {
        let url = Bundle.main.url(forResource: resource, withExtension: "txt")
        lines = url.flatMap { try? Data(contentsOf: $0, options: .mappedIfSafe) } ?? Data()
    }

    init(lines: Data) {
        self.lines = lines
    }

    static func lines(for names: [String: Weights]) -> Data {
        let sortedNames = names.sorted { $0.key.utf8.lexicographicallyPrecedes($1.key.utf8) }
        let lines = sortedNames.map { name, weights in
            let codes = weights.sorted { $0.key < $1.key }.map { "\($0.key)\($0.value)" }
            return "\(name)\t\(codes.joined(separator: " "))\n"
        }
        return Data(lines.joined().utf8)
    }

    func weights(of name: String) -> Weights {
        let line = line(at: startOfFirstLine(notBefore: name))
        return line.name.elementsEqual(name.utf8) ? Self.weights(from: line.codes) : [:]
    }

    func names(withPrefix prefix: String) -> [String: Weights] {
        var names: [String: Weights] = [:]
        var start = startOfFirstLine(notBefore: prefix)
        while start < lines.endIndex {
            let line = line(at: start)
            guard line.name.starts(with: prefix.utf8) else { break }
            names[String(decoding: line.name, as: UTF8.self)] = Self.weights(from: line.codes)
            start = line.end
        }
        return names
    }

    private func startOfFirstLine(notBefore name: String) -> Int {
        var lowerBound = lines.startIndex
        var upperBound = lines.endIndex
        while lowerBound < upperBound {
            let middle = lowerBound + (upperBound - lowerBound) / 2
            let start = lines[lowerBound..<middle].lastIndex(of: Self.newline).map { $0 + 1 } ?? lowerBound
            let line = line(at: start)
            if line.name.lexicographicallyPrecedes(name.utf8) {
                lowerBound = line.end
            } else {
                upperBound = start
            }
        }
        return lowerBound
    }

    private func line(at start: Int) -> (name: Data, codes: Data, end: Int) {
        let rest = lines[start...]
        let end = rest.firstIndex(of: Self.newline) ?? rest.endIndex
        let nameEnd = rest[..<end].firstIndex(of: Self.separator) ?? end
        return (rest[..<nameEnd], rest[nameEnd..<end].dropFirst(), min(end + 1, lines.endIndex))
    }

    private static func weights(from codes: Data) -> Weights {
        String(decoding: codes, as: UTF8.self).split(separator: " ").reduce(into: [:]) { weights, entry in
            weights[String(entry.prefix(codeLength))] = Int(entry.dropFirst(codeLength))
        }
    }
}
