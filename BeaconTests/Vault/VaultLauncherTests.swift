import AppKit
import Testing
@testable import Beacon

@MainActor
struct VaultLauncherTests {

    @Test func droppedMediaIsShownAndPasted() async throws {
        let fixture = try VaultFixture()
        defer { fixture.cleanUp() }
        let workspace = WorkspaceSpy()
        let model = fixture.makeLauncher(workspace: workspace)
        var dismissalCount = 0
        model.onDismiss = {
            #expect(workspace.pasteCount == 0)
            dismissalCount += 1
        }
        try await fixture.addFiles(named: "Dog.png")

        model.addToVault([
            try fixture.makeFile(named: "Text.txt"),
            try fixture.makeFile(named: "Cat.png", containing: ClipboardFixture.image())
        ])
        #expect(model.isShowingVault)
        try await waitUntil { model.errorMessage != nil }
        #expect(model.errorMessage?.hasPrefix("Couldn’t add “Text.txt” to the vault. ") == true)
        #expect(model.results.map(\.title) == ["Cat", "Dog"])
        #expect(model.results.first?.thumbnail != nil)
        #expect(model.results.first?.subtitle.contains(" · ") == true)

        model.runSelected()
        model.runSelected()
        try await waitUntil { workspace.pasteCount == 1 }
        #expect(dismissalCount == 1)
        #expect(fixture.pastedFile?.lastPathComponent == "Cat.png")
    }

    @Test func vaultIsFoundSearchedAndCopiedFrom() async throws {
        let fixture = try VaultFixture()
        defer { fixture.cleanUp() }
        try await fixture.addFiles(named: "Cat.png", "Dog.png")
        let workspace = WorkspaceSpy()
        let model = LauncherModel(
            defaults: isolatedDefaults(named: #function), vault: fixture.reopenedVault(), workspace: workspace)
        var isDismissed = false
        model.onDismiss = { isDismissed = true }
        model.query = "vault"
        try #require(model.selectedResult?.id == LauncherResultID.vault)
        model.runSelected()
        try await waitUntil { model.results.map(\.title) == ["Dog", "Cat"] }

        model.query = "cat"
        #expect(model.results.map(\.title) == ["Cat"])
        let cat = try #require(model.vault.items.last)
        #expect(
            model.options(for: try #require(model.selectedResult)).map(\.title) == [
                "Paste", "Copy", "Rename…", "Delete"
            ])
        #expect(model.chooseOption(.copyVaultItem(cat)))
        try await waitUntil { isDismissed }
        #expect(workspace.pasteCount == 0)
        #expect(fixture.pastedFile?.lastPathComponent == "Cat.png")
    }

    @Test func itemIsRenamedOnAPageOfItsOwn() async throws {
        let fixture = try VaultFixture()
        defer { fixture.cleanUp() }
        try await fixture.addFiles(named: "Cat.png", "Dog.png")
        let cat = try #require(fixture.vault.items.last)
        let model = fixture.makeLauncher()
        model.openVault()
        model.selectResult(at: 1)
        #expect(model.chooseOption(.renameVaultItem(cat)))
        #expect(model.query == "Cat")
        model.query = " "
        #expect(model.results.isEmpty)
        model.goBack()
        #expect(model.isShowingVault)
        #expect(model.query.isEmpty)

        model.openVaultItemName(of: cat)
        model.query = " Party cat "
        #expect(model.results.map(\.target) == [.saveVaultItemName(cat, "Party cat")])
        model.runSelected()
        #expect(model.isShowingVault)
        try await waitUntil { model.results.map(\.title) == ["Dog", "Party cat"] }
        #expect(model.selectedResult?.title == "Party cat")
        model.goBack()
        #expect(!model.isShowingPage)
    }

    @Test func itemIsDeletedOnlyAfterAConfirmation() async throws {
        let fixture = try VaultFixture()
        defer { fixture.cleanUp() }
        try await fixture.addFiles(named: "Cat.png", "Dog.png")
        let model = fixture.makeLauncher()
        model.openVault()

        for _ in 1...2 {
            model.deleteSelected()
            #expect(model.optionsMenu?.selectedOption.title == "Delete")
            #expect(model.optionsMenu?.isConfirming == true)
        }
        model.goBack()
        #expect(model.optionsMenu == nil)
        #expect(model.isShowingVault)
        #expect(fixture.vault.items.count == 2)

        model.deleteSelected()
        model.runSelected()
        try await waitUntil { model.results.map(\.title) == ["Cat"] }
        #expect(model.optionsMenu == nil)
    }

    @Test func failuresAreShown() async throws {
        let fixture = try VaultFixture()
        defer { fixture.cleanUp() }
        try await fixture.addFiles(named: "Cat.png")
        try FileManager.default.removeItem(
            at: fixture.storeDirectory.appending(path: fixture.vault.items[0].id.uuidString))
        let workspace = WorkspaceSpy()
        let model = fixture.makeLauncher(workspace: workspace)
        model.openVault()
        model.runSelected()
        try await waitUntil { model.errorMessage?.hasPrefix("Couldn’t copy “Cat”. ") == true }
        #expect(workspace.pasteCount == 0)

        try Data().write(to: fixture.storeDirectory.appending(path: "Index"))
        let damagedModel = LauncherModel(
            defaults: isolatedDefaults(named: "damaged"), vault: fixture.reopenedVault())
        damagedModel.openVault()
        try await waitUntil { damagedModel.errorMessage?.hasPrefix("Couldn’t open the vault. ") == true }
    }
}
