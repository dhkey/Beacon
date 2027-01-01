import Foundation
import UniformTypeIdentifiers

nonisolated struct VaultItem: Codable, Identifiable, Hashable, Sendable {
    private static let maximumFileNameByteCount = 200

    let id: UUID
    var name: String
    let type: String
    let byteCount: Int
    var date: Date
    let digest: Data
    let thumbnail: Data?

    var contentType: UTType? {
        UTType(type)
    }

    var fileName: String {
        var name = name.prefix(Self.maximumFileNameByteCount).components(
            separatedBy: CharacterSet(charactersIn: "/:").union(CharacterSet(charactersIn: "\0"..."\u{1F}"))
        )
        .joined(separator: "-")
        .trimmingCharacters(in: CharacterSet(charactersIn: ".").union(.whitespaces))
        while name.decomposedStringWithCanonicalMapping.utf8.count > Self.maximumFileNameByteCount {
            name.removeLast()
        }
        return [name.isEmpty ? "Media" : name, contentType?.preferredFilenameExtension]
            .compactMap(\.self)
            .joined(separator: ".")
    }
}
