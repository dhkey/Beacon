import AppKit
import CryptoKit
import UniformTypeIdentifiers

nonisolated enum ClipboardImage {
    static let maximumCopiedByteCount = 100_000_000
    static let maximumSavedByteCount = 25_000_000

    /// Applications often offer the same image in several formats. The first ones keep animation and transparency.
    static let pasteboardTypes = [UTType.gif, .png, .heic, .jpeg, .tiff].map {
        NSPasteboard.PasteboardType($0.identifier)
    }

    /// Decoding a large image takes a while and a lot of memory, so it runs off the main actor and frees it at once.
    @concurrent
    static func prepare(
        _ copied: Data,
        type: NSPasteboard.PasteboardType
    ) async -> (data: Data, image: ClipboardHistory.Image)? {
        autoreleasepool {
            guard copied.count <= maximumCopiedByteCount,
                let source = ImageSource(copied),
                let thumbnail = source.thumbnail()
            else { return nil }

            let isUncompressed = type.rawValue == UTType.tiff.identifier
            guard let data = isUncompressed ? source.png() : copied,
                data.count <= maximumSavedByteCount
            else { return nil }
            return (
                data,
                ClipboardHistory.Image(
                    type: isUncompressed ? UTType.png.identifier : type.rawValue,
                    width: source.width,
                    height: source.height,
                    byteCount: data.count,
                    digest: Data(SHA256.hash(data: data)),
                    thumbnail: thumbnail
                )
            )
        }
    }

    @concurrent
    static func decode(_ data: Data, fitting size: CGSize) async -> CGImage? {
        autoreleasepool {
            ImageSource(data)?.image(fitting: size)
        }
    }
}
