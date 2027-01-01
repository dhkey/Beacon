import Foundation
import ImageIO
import UniformTypeIdentifiers

nonisolated struct ImageSource {
    static let thumbnailSize = CGSize(width: 72, height: 40)
    static let thumbnailPixelSize = CGSize(
        width: thumbnailSize.width * displayScale, height: thumbnailSize.height * displayScale)
    private static let maximumPixelCount = 100_000_000
    private static let maximumSideLength = 100_000
    private static let displayScale = 2.0

    let width: Int
    let height: Int
    private let source: CGImageSource

    init?(_ data: Data) {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        let validSideLengths = 1...Self.maximumSideLength
        guard let source = CGImageSourceCreateWithData(data as CFData, options),
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let width = properties[kCGImagePropertyPixelWidth] as? Int,
            let height = properties[kCGImagePropertyPixelHeight] as? Int,
            validSideLengths.contains(width), validSideLengths.contains(height),
            width * height <= Self.maximumPixelCount
        else { return nil }
        let orientation = properties[kCGImagePropertyOrientation] as? UInt32 ?? CGImagePropertyOrientation.up.rawValue
        let isTurnedSideways = orientation >= CGImagePropertyOrientation.leftMirrored.rawValue
        (self.width, self.height) = isTurnedSideways ? (height, width) : (width, height)
        self.source = source
    }

    func image(fitting size: CGSize) -> CGImage? {
        let scale = min(1, Self.displayScale * min(size.width / Double(width), size.height / Double(height)))
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCache: false,
            kCGImageSourceThumbnailMaxPixelSize: max(1, Int(Double(max(width, height)) * scale))
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    func thumbnail() -> Data? {
        image(fitting: Self.thumbnailSize).flatMap(Self.png)
    }

    func png() -> Data? {
        Self.png { CGImageDestinationAddImageFromSource($0, source, 0, nil) }
    }

    static func png(of image: CGImage) -> Data? {
        png { CGImageDestinationAddImage($0, image, nil) }
    }

    private static func png(_ addImage: (CGImageDestination) -> Void) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else {
            return nil
        }
        addImage(destination)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }
}
