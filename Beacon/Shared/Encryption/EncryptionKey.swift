import CryptoKit
import Foundation
import Synchronization

/// A key that encrypts files of Beacon, such as the clipboard history. Its own file holds only the name under which the
/// keychain has it.
nonisolated final class EncryptionKey: Sendable {
    private struct Saved {
        let id: String
        let key: SymmetricKey
    }

    private let idURL: URL
    private let keychain: EncryptionKeychain
    private let saved = Mutex<Saved?>(nil)

    init(idURL: URL, keychain: EncryptionKeychain) {
        self.idURL = idURL
        self.keychain = keychain
    }

    func load() throws -> SymmetricKey? {
        try saved.withLock { saved in
            if let saved { return saved.key }
            guard let id = readID(),
                let data = try keychain.key(withID: id)
            else { return nil }
            let key = SymmetricKey(data: data)
            saved = Saved(id: id, key: key)
            return key
        }
    }

    func make() throws -> SymmetricKey {
        try saved.withLock { saved in
            let key = SymmetricKey(size: .bits256)
            let id = UUID().uuidString
            try keychain.add(key.withUnsafeBytes { Data($0) }, withID: id)
            do {
                try writeID(id)
            } catch {
                keychain.remove(id: id)
                throw error
            }
            saved = Saved(id: id, key: key)
            return key
        }
    }

    /// Encrypts the data, with a new key if there is none. The name of the file is authenticated too, so one file cannot
    /// take the place of another.
    func seal(_ data: Data, forFileNamed name: String) throws -> Data {
        let key = try load() ?? make()
        return try AES.GCM.seal(data, using: key, authenticating: Data(name.utf8)).combined!
    }

    func open(_ data: Data, ofFileNamed name: String) -> Data? {
        guard let key = try? load(), let box = try? AES.GCM.SealedBox(combined: data) else { return nil }
        return try? AES.GCM.open(box, using: key, authenticating: Data(name.utf8))
    }

    func write(_ data: Data, to url: URL) throws {
        try seal(data, forFileNamed: url.lastPathComponent).write(to: url, options: .atomic)
    }

    func read(_ url: URL) -> Data? {
        (try? Data(contentsOf: url)).flatMap { open($0, ofFileNamed: url.lastPathComponent) }
    }

    func remove() {
        saved.withLock { saved in
            if let id = saved?.id ?? readID() {
                keychain.remove(id: id)
            }
            saved = nil
            try? FileManager.default.removeItem(at: idURL)
        }
    }

    /// Throws while the keychain is locked, even if the key was loaded before.
    func checkAccess() throws {
        guard let id = readID() else { return }
        _ = try keychain.key(withID: id)
    }

    func handOver(_ add: (Data) throws -> String) throws {
        _ = try load()
        try saved.withLock { saved in
            guard let previous = saved else { return }
            let id = try add(previous.key.withUnsafeBytes { Data($0) })
            try writeID(id)
            saved = Saved(id: id, key: previous.key)
            keychain.remove(id: previous.id)
        }
    }

    private func readID() -> String? {
        try? String(contentsOf: idURL, encoding: .utf8)
    }

    private func writeID(_ id: String) throws {
        try Data(id.utf8).write(to: idURL, options: .atomic)
    }
}
