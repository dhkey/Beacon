import CryptoKit
import Foundation
import UniformTypeIdentifiers

/// The person's own collection, so unlike the clipboard history, it is never deleted or replaced because it cannot be
/// read.
actor VaultStore {
    enum Failure: LocalizedError {
        case unreadableVault
        case unreadableItem

        var errorDescription: String? {
            switch self {
            case .unreadableVault:
                "It is damaged or was saved by another copy of Beacon. Nothing in it was changed."
            case .unreadableItem:
                "The saved file is missing or damaged."
            }
        }
    }

    private enum FileName {
        static let index = "Index"
        static let key = "Key"
    }

    private let directory: URL
    private nonisolated let decryptedDirectory: URL
    private nonisolated let key: EncryptionKey
    private var items: [VaultItem]?
    private var decryptedItemID: UUID?

    init(directory: URL, temporaryDirectory: URL, keychain: EncryptionKeychain) {
        self.directory = directory.appending(path: "Vault", directoryHint: .isDirectory)
        decryptedDirectory = temporaryDirectory.appending(path: "Vault", directoryHint: .isDirectory)
        key = EncryptionKey(idURL: self.directory.appending(path: FileName.key), keychain: keychain)
    }

    nonisolated func checkKeyAccess() throws {
        try key.checkAccess()
    }

    nonisolated func handOver(to update: Updater.VerifiedUpdate) {
        try? key.handOver { try EncryptionKeyHandover.send($0, to: update) }
    }

    func load() throws -> [VaultItem] {
        if let items { return items }
        let savedItems = try readItems()
        items = savedItems
        return savedItems
    }

    func add(_ file: VaultFile) throws -> [VaultItem] {
        let items = try load()
        if items.isEmpty {
            // A file without an index makes the vault unreadable.
            try save([])
        }
        let digest = Data(SHA256.hash(data: file.data))
        let existingItem = items.first { $0.digest == digest }
        var item =
            existingItem
            ?? VaultItem(
                id: UUID(),
                name: file.name,
                type: file.type.identifier,
                byteCount: file.data.count,
                date: .now,
                digest: digest,
                thumbnail: file.thumbnail
            )
        item.date = .now
        do {
            try key.write(file.data, to: fileURL(item.id))
            return try save([item] + items.filter { $0.id != item.id })
        } catch {
            if existingItem == nil {
                removeFile(item.id)
            }
            throw error
        }
    }

    func rename(_ id: UUID, to name: String) throws -> [VaultItem] {
        var items = try load()
        for index in items.indices where items[index].id == id {
            items[index].name = name
        }
        return try save(items)
    }

    func remove(_ id: UUID) throws -> [VaultItem] {
        let items = try save(load().filter { $0.id != id })
        removeFile(id)
        if decryptedItemID == id {
            removeDecryptedFile()
        }
        return items
    }

    func decryptedFile(of item: VaultItem) throws -> URL {
        guard let data = key.read(fileURL(item.id)) else { throw Failure.unreadableItem }
        removeDecryptedFile()
        try FileManager.default.createPrivateDirectory(at: decryptedDirectory)
        let file = decryptedDirectory.appending(path: item.fileName)
        try data.write(to: file, options: .atomic)
        decryptedItemID = item.id
        return file
    }

    nonisolated func removeDecryptedFile() {
        try? FileManager.default.removeItem(at: decryptedDirectory)
    }

    private func readItems() throws -> [VaultItem] {
        guard FileManager.default.fileExists(atPath: directory.path) else { return [] }
        let fileIDs = try savedFileIDs()
        guard FileManager.default.fileExists(atPath: indexURL.path) || !fileIDs.isEmpty else { return [] }
        guard try key.load() != nil,
            let data = key.read(indexURL),
            let items = try? JSONDecoder().decode([VaultItem].self, from: data)
        else { throw Failure.unreadableVault }
        for id in fileIDs.subtracting(items.map(\.id)) {
            try? FileManager.default.removeItem(at: fileURL(id))
        }
        return items
    }

    private func savedFileIDs() throws -> Set<UUID> {
        try Set(FileManager.default.contentsOfDirectory(atPath: directory.path).compactMap(UUID.init))
    }

    /// An empty vault needs no key, and without one it cannot become unreadable. The key must stay until nothing
    /// encrypted with it is left.
    private func removeFile(_ id: UUID) {
        try? FileManager.default.removeItem(at: fileURL(id))
        guard items?.isEmpty == true, (try? savedFileIDs())?.isEmpty == true,
            (try? FileManager.default.removeItem(at: indexURL)) != nil
        else { return }
        key.remove()
    }

    @discardableResult
    private func save(_ items: [VaultItem]) throws -> [VaultItem] {
        try FileManager.default.createPrivateDirectory(at: directory)
        try key.write(JSONEncoder().encode(items), to: indexURL)
        self.items = items
        return items
    }

    private var indexURL: URL {
        directory.appending(path: FileName.index)
    }

    private func fileURL(_ id: UUID) -> URL {
        directory.appending(path: id.uuidString)
    }
}
