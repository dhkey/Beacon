import AppKit

@MainActor
final class ThumbnailCache {
    private var images: [UUID: NSImage] = [:]

    func image(for id: UUID, from data: Data) -> NSImage? {
        if let image = images[id] { return image }
        let image = NSImage(data: data)
        images[id] = image
        return image
    }

    func removeImages(notIn ids: [UUID]) {
        let ids = Set(ids)
        images = images.filter { ids.contains($0.key) }
    }
}
