import AppKit
import UniformTypeIdentifiers

extension LauncherResult {
    static let vault = LauncherResult(
        id: LauncherResultID.vault,
        title: "Vault",
        subtitle: "Keep images, videos, and audio to paste again",
        symbolName: "archivebox.fill",
        tint: .clay,
        target: .vault
    )
}

@MainActor
final class VaultResults {
    private let thumbnails = ThumbnailCache()

    func result(for item: VaultItem) -> LauncherResult {
        LauncherResult(
            id: "vault:\(item.id.uuidString)",
            title: item.name,
            subtitle: [
                item.contentType?.localizedDescription,
                item.byteCount.formatted(.byteCount(style: .file)),
                item.date.formatted(.relative(presentation: .named))
            ].compactMap(\.self).joined(separator: " · "),
            symbolName: Self.symbolName(for: item),
            tint: .clay,
            thumbnail: item.thumbnail.flatMap { thumbnails.image(for: item.id, from: $0) },
            target: .vaultItem(item)
        )
    }

    func removeThumbnails(notIn items: [VaultItem]) {
        thumbnails.removeImages(notIn: items.map(\.id))
    }

    static func renaming(_ item: VaultItem, to query: String) -> [LauncherResult] {
        let name = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return [] }
        return [
            LauncherResult(
                id: LauncherResultID.saveVaultItemName,
                title: "Save “\(name)”",
                subtitle: "Rename “\(item.name)”",
                symbolName: "pencil",
                tint: .clay,
                target: .saveVaultItemName(item, name)
            )
        ]
    }

    static func options(for item: VaultItem) -> [ResultOption] {
        [
            ResultOption(title: "Paste", symbolName: "arrow.down.doc", action: .pasteVaultItem(item)),
            ResultOption(title: "Copy", symbolName: "doc.on.doc", action: .copyVaultItem(item)),
            ResultOption(title: "Rename…", symbolName: "pencil", action: .renameVaultItem(item)),
            ResultOption(
                title: "Delete",
                symbolName: "trash",
                isDestructive: true,
                confirmationTitle: "Confirm Delete",
                action: .removeVaultItem(item)
            )
        ]
    }

    private static func symbolName(for item: VaultItem) -> String {
        guard let type = item.contentType else { return "doc" }
        if type.conforms(to: .image) { return "photo" }
        return type.conforms(to: .movie) ? "film" : "waveform"
    }
}
