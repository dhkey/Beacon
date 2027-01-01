import Foundation
import Synchronization
import Testing
@testable import Beacon

@MainActor
struct VaultStoreTests {

    @Test func itemsAreEncryptedOnDisk() async throws {
        let fixture = try VaultFixture()
        defer { fixture.cleanUp() }
        let png = try ClipboardFixture.image(width: 40, height: 30)
        try await fixture.vault.add(fixture.makeFile(named: "Secret cat.png", containing: png))

        #expect(fixture.savedFiles.count == 3)
        for data in try fixture.savedContents.values {
            #expect(data.range(of: Data("Secret".utf8)) == nil)
            #expect(data.range(of: png.prefix(8)) == nil)
        }
        let attributes = try FileManager.default.attributesOfItem(atPath: fixture.storeDirectory.path)
        #expect(attributes[.posixPermissions] as? Int == 0o700)
    }

    @Test(arguments: ["missing key", "missing key file", "damaged index", "missing index"])
    func unreadableVaultIsLeftUnchanged(reason: String) async throws {
        let fixture = try VaultFixture()
        defer { fixture.cleanUp() }
        try await fixture.addFiles(named: "Cat.png")
        let indexURL = fixture.storeDirectory.appending(path: "Index")
        switch reason {
        case "missing key": fixture.keychain.state.withLock { $0.keys = [:] }
        case "missing key file":
            try FileManager.default.removeItem(at: fixture.storeDirectory.appending(path: "Key"))
        case "damaged index": try Data("damaged".utf8).write(to: indexURL)
        default: try FileManager.default.removeItem(at: indexURL)
        }
        let contents = try fixture.savedContents

        let vault = fixture.reopenedVault()
        await #expect(throws: VaultStore.Failure.unreadableVault) { try await vault.load() }
        let dog = try fixture.makeFile(named: "Dog.png")
        await #expect(throws: VaultStore.Failure.unreadableVault) { try await vault.add(dog) }
        #expect(vault.items.isEmpty)
        #expect(try fixture.savedContents == contents)
    }

    @Test func fileIsNotKeptWhenItsItemCannotBeSaved() async throws {
        let fixture = try VaultFixture()
        defer { fixture.cleanUp() }
        try await fixture.addFiles(named: "Cat.png")
        let contents = try fixture.savedContents
        let indexPath = fixture.storeDirectory.appending(path: "Index").path
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: indexPath)

        for name in ["Dog.png", "Cat.png"] {
            await #expect(throws: CocoaError.self) { try await fixture.addFiles(named: name) }
        }
        try FileManager.default.setAttributes([.immutable: false], ofItemAtPath: indexPath)
        #expect(fixture.vault.items.map(\.name) == ["Cat"])
        #expect(Set(try fixture.savedContents.keys) == Set(contents.keys))
        try await fixture.vault.copy(fixture.vault.items[0])
    }

    @Test func emptyVaultNeedsNoKey() async throws {
        let fixture = try VaultFixture()
        defer { fixture.cleanUp() }
        try await fixture.addFiles(named: "Cat.png", "Dog.png")
        try await fixture.vault.remove(fixture.vault.items[0])
        #expect(fixture.savedFiles.count == 3)
        try await fixture.vault.remove(fixture.vault.items[0])
        #expect(fixture.savedFiles.isEmpty)
        #expect(fixture.keychain.state.withLock { $0.keys.isEmpty })

        try await fixture.addFiles(named: "Bird.mp3")
        let reopened = fixture.reopenedVault()
        try await reopened.load()
        #expect(reopened.items.map(\.name) == ["Bird"])
    }

    @Test func lockedKeychainIsTriedAgain() async throws {
        let fixture = try VaultFixture()
        defer { fixture.cleanUp() }
        try await fixture.addFiles(named: "Cat.png")
        fixture.keychain.state.withLock { $0.isLocked = true }
        let vault = fixture.reopenedVault()
        await #expect(throws: InMemoryEncryptionKeychain.Locked.self) { try await vault.load() }

        fixture.keychain.state.withLock { $0.isLocked = false }
        try await vault.add(fixture.makeFile(named: "Dog.png"))
        #expect(vault.items.map(\.name) == ["Dog", "Cat"])
    }

    @Test func filesWithoutAnItemAreRemovedOnlyFromAReadableVault() async throws {
        let fixture = try VaultFixture()
        defer { fixture.cleanUp() }
        try await fixture.addFiles(named: "Cat.png")
        let savedNames = Set(fixture.savedFiles.map(\.lastPathComponent))
        for name in [UUID().uuidString, "Notes"] {
            try Data().write(to: fixture.storeDirectory.appending(path: name))
        }

        try await fixture.reopenedVault().load()
        #expect(Set(fixture.savedFiles.map(\.lastPathComponent)) == savedNames.union(["Notes"]))
    }
}
