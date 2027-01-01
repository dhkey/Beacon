import AppKit
import Testing
@testable import Beacon

@MainActor
struct VaultTests {

    @Test func changesAreKeptWhenTheVaultIsOpenedAgain() async throws {
        let fixture = try VaultFixture()
        defer { fixture.cleanUp() }
        try await fixture.addFiles(named: "Cat.png", "Dog.mp4", "Bird.mp3")
        let (bird, dog) = (fixture.vault.items[0], fixture.vault.items[1])
        async let renaming: Void = fixture.vault.rename(dog, to: "Happy dog")
        async let removing: Void = fixture.vault.remove(bird)
        _ = try await (renaming, removing)
        #expect(fixture.vault.items.map(\.name) == ["Happy dog", "Cat"])
        #expect(fixture.savedFiles.count == 4)

        let reopened = fixture.reopenedVault()
        try await reopened.load()
        #expect(reopened.items == fixture.vault.items)
    }

    @Test func sameContentIsKeptOnceAndMovesToTheTop() async throws {
        let fixture = try VaultFixture()
        defer { fixture.cleanUp() }
        try await fixture.addFiles(named: "Cat.png", "Dog.png")
        let cat = try #require(fixture.vault.items.last)
        try await fixture.vault.rename(cat, to: "Party")
        try FileManager.default.removeItem(at: fixture.storeDirectory.appending(path: cat.id.uuidString))

        try await fixture.vault.add(fixture.makeFile(named: "Copy.png", containing: Data("Cat.png".utf8)))
        #expect(fixture.vault.items.map(\.name) == ["Party", "Dog"])
        #expect(fixture.vault.items.first?.id == cat.id)
        try await fixture.vault.copy(cat)
        #expect(fixture.pastedFile != nil)
    }

    @Test func searchMatchesEveryWordOfTheName() async throws {
        let fixture = try VaultFixture()
        defer { fixture.cleanUp() }
        try await fixture.addFiles(named: "Dancing cat.png", "Sleeping cat.png")
        #expect(fixture.vault.items(matching: " ").count == 2)
        #expect(fixture.vault.items(matching: "CAT danc").map(\.name) == ["Dancing cat"])
        #expect(fixture.vault.items(matching: "dancing dog").isEmpty)
    }

    @Test func copyingPutsOnlyTheLastFileOnTheDisk() async throws {
        let fixture = try VaultFixture()
        defer { fixture.cleanUp() }
        try await fixture.addFiles(named: "Cat.png", "Dog.mp4")
        let (dog, cat) = (fixture.vault.items[0], fixture.vault.items[1])
        try await fixture.vault.copy(cat)
        let catFile = try #require(fixture.pastedFile)
        #expect(catFile.lastPathComponent == "Cat.png")
        #expect(try Data(contentsOf: catFile) == Data("Cat.png".utf8))
        let folder = catFile.deletingLastPathComponent()
        let attributes = try FileManager.default.attributesOfItem(atPath: folder.path)
        #expect(attributes[.posixPermissions] as? Int == 0o700)

        try await fixture.vault.copy(dog)
        #expect(fixture.pastedFile?.lastPathComponent == "Dog.mp4")
        #expect(!FileManager.default.fileExists(atPath: catFile.path))

        try await fixture.vault.remove(cat)
        #expect(fixture.pastedFile.map { FileManager.default.fileExists(atPath: $0.path) } == true)
        try await fixture.vault.remove(dog)
        #expect(!FileManager.default.fileExists(atPath: folder.path))

        try await fixture.addFiles(named: "Bird.mp3")
        try await fixture.vault.copy(fixture.vault.items[0])
        #expect(FileManager.default.fileExists(atPath: folder.path))
        fixture.vault.removeDecryptedFile()
        #expect(!FileManager.default.fileExists(atPath: folder.path))
    }

    @Test func vaultIsInUseDuringChangesAndUntilSomethingElseIsCopied() async throws {
        let fixture = try VaultFixture()
        defer { fixture.cleanUp() }
        var wasInUseDuringChange = false
        fixture.vault.onChange = { [unowned vault = fixture.vault] in wasInUseDuringChange = vault.isInUse }
        #expect(!fixture.vault.isInUse)
        try await fixture.addFiles(named: "Cat.png")
        #expect(wasInUseDuringChange)
        #expect(!fixture.vault.isInUse)

        try await fixture.vault.copy(fixture.vault.items[0])
        #expect(fixture.vault.isInUse)
        fixture.pasteboard.clearContents()
        #expect(!fixture.vault.isInUse)
    }

    @Test func copiedFilesAreNotRecordedInTheClipboardHistory() async throws {
        let fixture = try VaultFixture()
        defer { fixture.cleanUp() }
        let history = ClipboardHistory(
            defaults: isolatedDefaults(named: #function), pasteboard: fixture.pasteboard)
        await history.load()
        try await fixture.addFiles(named: "Cat.png")
        try await fixture.vault.copy(fixture.vault.items[0])
        history.checkPasteboard()
        await history.waitUntilSaved()
        #expect(history.entries.isEmpty)
    }

    @Test(arguments: [
        ("../a:b/c\n", "-a-b-c-.png"),
        (" .. ", "Media.png"),
        (String(repeating: "я", count: 300), String(repeating: "я", count: 100) + ".png"),
        (String(repeating: "👨‍👩‍👧‍👦", count: 20), String(repeating: "👨‍👩‍👧‍👦", count: 8) + ".png")
    ])
    func fileNameIsSafe(name: String, expected: String) {
        let item = VaultItem(
            id: UUID(), name: name, type: "public.png", byteCount: 0, date: .now, digest: Data(), thumbnail: nil)
        #expect(item.fileName == expected)
    }
}
