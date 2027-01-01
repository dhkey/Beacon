import AppKit
import Observation

@MainActor
@Observable
final class Vault {
    private(set) var items: [VaultItem] = []

    @ObservationIgnored var onChange: (() -> Void)?

    private let store: VaultStore
    private let pasteboard: NSPasteboard
    @ObservationIgnored private var lastChange: Task<Void, Error>?
    @ObservationIgnored private var runningOperationCount = 0
    @ObservationIgnored private var copiedChangeCount: Int?

    init(store: VaultStore, pasteboard: NSPasteboard = .general) {
        self.store = store
        self.pasteboard = pasteboard
    }

    /// Quitting now would interrupt an operation or delete the file that can still be pasted.
    var isInUse: Bool {
        runningOperationCount > 0 || pasteboard.changeCount == copiedChangeCount
    }

    func load() async throws {
        try await updateItems { try await $0.load() }
    }

    func add(_ file: URL) async throws {
        try await updateItems { try await $0.add(VaultFile.read(file)) }
    }

    func rename(_ item: VaultItem, to name: String) async throws {
        try await updateItems { try await $0.rename(item.id, to: name) }
    }

    func remove(_ item: VaultItem) async throws {
        try await updateItems { try await $0.remove(item.id) }
    }

    func copy(_ item: VaultItem) async throws {
        runningOperationCount += 1
        defer { runningOperationCount -= 1 }
        let file = try await store.decryptedFile(of: item)
        pasteboard.clearContents()
        pasteboard.writeObjects([file as NSURL])
        copiedChangeCount = pasteboard.changeCount
    }

    func removeDecryptedFile() {
        store.removeDecryptedFile()
    }

    func items(matching query: String) -> [VaultItem] {
        items.filter { SearchMatcher.containsEveryWord(of: query, in: $0.name) }
    }

    /// One after another, so that an earlier change cannot bring back the items from before a later one.
    private func updateItems(_ change: @escaping (VaultStore) async throws -> [VaultItem]) async throws {
        runningOperationCount += 1
        defer { runningOperationCount -= 1 }
        let previousChange = lastChange
        let task = Task {
            _ = await previousChange?.result
            items = try await change(store)
            onChange?()
        }
        lastChange = task
        try await task.value
    }
}
