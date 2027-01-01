import Foundation
import Synchronization
import Testing
@testable import Beacon

@MainActor
struct EncryptionKeyTests {

    @Test func keyIsReplacedOnlyWhenTheUpdateAddedIt() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let keychain = InMemoryEncryptionKeychain()
        let idURL = directory.appending(path: "Key")
        let key = EncryptionKey(idURL: idURL, keychain: keychain)
        try key.handOver { _ in
            Issue.record("There is no key yet")
            return ""
        }

        let saved = try key.make()
        keychain.state.withLock { $0.isLocked = true }
        #expect(throws: InMemoryEncryptionKeychain.Locked.self) { try key.checkAccess() }
        keychain.state.withLock { $0.isLocked = false }
        try key.checkAccess()
        #expect(throws: CancellationError.self) { try key.handOver { _ in throw CancellationError() } }
        #expect(try EncryptionKey(idURL: idURL, keychain: keychain).load() == saved)

        try EncryptionKey(idURL: idURL, keychain: keychain).handOver { data in
            try keychain.add(data, withID: "update")
            return "update"
        }
        #expect(keychain.state.withLock { Array($0.keys.keys) } == ["update"])
        #expect(try EncryptionKey(idURL: idURL, keychain: keychain).load() == saved)
    }

    @Test func keyIsNotSentToAnApplicationOtherThanTheVerifiedOne() throws {
        let update = Updater.VerifiedUpdate(applicationURL: Bundle.main.bundleURL, codeHash: Data(count: 20))
        #expect(throws: EncryptionKeyHandover.Failure.unexpectedApplication) {
            try EncryptionKeyHandover.send(Data(count: 32), to: update)
        }
    }
}
