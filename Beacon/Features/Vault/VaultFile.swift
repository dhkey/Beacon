import AVFoundation
import UniformTypeIdentifiers

nonisolated struct VaultFile: Sendable {
    enum Failure: LocalizedError {
        case notMedia
        case tooLarge

        var errorDescription: String? {
            switch self {
            case .notMedia: "The vault keeps only images, videos, and audio."
            case .tooLarge:
                "The vault keeps files of up to \(VaultFile.maximumByteCount.formatted(.byteCount(style: .file)))."
            }
        }
    }

    static let maximumByteCount = 100_000_000
    private static let acceptedTypes = [UTType.image, .movie, .audio]

    let name: String
    let type: UTType
    let data: Data
    let thumbnail: Data?

    static func isMedia(_ url: URL) -> Bool {
        (try? mediaType(of: url)) != nil
    }

    @concurrent
    static func read(_ url: URL) async throws -> VaultFile {
        let type = try mediaType(of: url)
        guard let byteCount = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize, byteCount <= maximumByteCount
        else { throw Failure.tooLarge }
        let data = try Data(contentsOf: url)
        return VaultFile(
            name: url.deletingPathExtension().lastPathComponent,
            type: type,
            data: data,
            thumbnail: type.conforms(to: .movie) ? await videoThumbnail(of: url) : ImageSource(data)?.thumbnail()
        )
    }

    private static func mediaType(of url: URL) throws -> UTType {
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .contentTypeKey])
        guard values.isRegularFile == true, let type = values.contentType,
            acceptedTypes.contains(where: type.conforms)
        else { throw Failure.notMedia }
        return type
    }

    private static func videoThumbnail(of url: URL) async -> Data? {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = ImageSource.thumbnailPixelSize
        return try? await ImageSource.png(of: generator.image(at: .zero).image)
    }
}
