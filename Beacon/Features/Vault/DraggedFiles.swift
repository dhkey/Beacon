import AppKit

enum DraggedFiles {
    private static let legacyType = NSPasteboard.PasteboardType("NSFilenamesPboardType")
    static let types = [NSPasteboard.PasteboardType.fileURL, legacyType]

    /// Some applications offer a file address, but replace it with the legacy type once the address is read.
    static func urls(on pasteboard: NSPasteboard) -> [URL] {
        let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
        if let urls, !urls.isEmpty { return urls }
        let paths = pasteboard.propertyList(forType: legacyType) as? [String] ?? []
        return paths.map { URL(filePath: $0) }
    }
}
