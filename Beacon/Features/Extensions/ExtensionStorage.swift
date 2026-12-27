import Foundation
import Synchronization

/// The JSON value that an extension keeps between its runs. It can hold answers of the person's services, so only their
/// own account can read the file.
nonisolated final class ExtensionStorage: Sendable {
    static let maximumSize = 1_000_000

    private let file: URL
    private let isRemoved = Mutex(false)

    init(file: URL) {
        self.file = file
    }

    func load() -> String? {
        try? String(contentsOf: file, encoding: .utf8)
    }

    func save(_ json: String) throws {
        guard json.utf8.count <= Self.maximumSize else {
            throw ExtensionError.storage("The extension tried to save too much data.")
        }
        try isRemoved.withLock { isRemoved in
            guard !isRemoved else { throw ExtensionError.storage("The extension was uninstalled.") }
            let fileManager = FileManager.default
            try fileManager.createDirectory(
                at: file.deletingLastPathComponent(),
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
            try Data(json.utf8).write(to: file, options: .atomic)
            try fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        }
    }

    /// Deletes the data for good: a script that still runs cannot save it again.
    func remove() {
        isRemoved.withLock { isRemoved in
            isRemoved = true
            try? FileManager.default.removeItem(at: file)
        }
    }
}
