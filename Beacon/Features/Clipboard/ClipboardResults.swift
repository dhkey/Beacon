import AppKit

@MainActor
final class ClipboardResults {
    private let workspace: Workspace
    private var iconsByBundleIdentifier: [String: NSImage] = [:]
    private let thumbnails = ThumbnailCache()

    init(workspace: Workspace) {
        self.workspace = workspace
    }

    func result(for entry: ClipboardHistory.Entry) -> LauncherResult {
        let date = entry.date.formatted(.relative(presentation: .named))
        return LauncherResult(
            id: "clipboard:\(entry.id.uuidString)",
            title: entry.image?.title ?? ClipboardHistory.preview(of: entry.text ?? ""),
            subtitle: entry.source.map { "\($0.name) · \(date)" } ?? date,
            symbolName: entry.image == nil ? "doc.plaintext" : "photo",
            tint: .sand,
            icon: icon(for: entry.source),
            thumbnail: entry.image.flatMap { thumbnails.image(for: entry.id, from: $0.thumbnail) },
            target: .clipboardEntry(entry)
        )
    }

    func removeThumbnails(notIn entries: [ClipboardHistory.Entry]) {
        thumbnails.removeImages(notIn: entries.map(\.id))
    }

    static func options(for entry: ClipboardHistory.Entry) -> [ResultOption] {
        let paste = ResultOption(title: "Paste", symbolName: "arrow.down.doc", action: .pasteClipboardEntry(entry))
        return (entry.image == nil ? [] : [paste]) + [
            ResultOption(title: "Copy", symbolName: "doc.on.doc", action: .copyClipboardEntry(entry)),
            ResultOption(
                title: "Delete", symbolName: "trash", isDestructive: true, action: .removeClipboardEntry(entry))
        ]
    }

    private func icon(for source: ClipboardHistory.Source?) -> NSImage? {
        guard let bundleIdentifier = source?.bundleIdentifier else { return nil }
        if let icon = iconsByBundleIdentifier[bundleIdentifier] { return icon }
        let icon = workspace.icon(forApplication: bundleIdentifier)
        iconsByBundleIdentifier[bundleIdentifier] = icon
        return icon
    }
}
