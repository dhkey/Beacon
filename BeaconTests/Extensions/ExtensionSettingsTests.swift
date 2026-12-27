import Foundation
import Synchronization
import Testing
@testable import Beacon

@MainActor
struct ExtensionSettingsTests {
    private static let address = "https://hook.example.com/secret"

    private let sandbox: ExtensionSandbox

    init() throws {
        sandbox = try ExtensionSandbox()
    }

    @Test func valuesMustFitTheirSetting() {
        #expect(ExtensionSettings.value(from: " \(Self.address)\n", for: .url) == Self.address)
        for text in ["", "hello", "http://hook.example.com/a", "https://localhost/a", "https://me:pw@example.com/a"] {
            #expect(ExtensionSettings.value(from: text, for: .url) == nil)
        }
        #expect(ExtensionSettings.value(from: " Bearer s3cret\n", for: .secret) == "Bearer s3cret")
        for text in ["", " ", "a\nX-Other: b", "ключ", String(repeating: "a", count: 513)] {
            #expect(ExtensionSettings.value(from: text, for: .secret) == nil)
        }
        #expect(ExtensionSettings.value(from: " Привет, team ", for: .text) == "Привет, team")
        for text in ["", " ", "a\nb", String(repeating: "a", count: 513)] {
            #expect(ExtensionSettings.value(from: text, for: .text) == nil)
        }
    }

    @Test func valuesAreSavedForThePersonOnlyUntilTheExtensionIsUninstalled() throws {
        let manager = try sandbox.installedManager(.live(settings: [.webhook]))
        let installedExtension = try #require(manager.installedExtension(withID: "test"))
        try manager.settings.setValue(Self.address, of: .webhook, ofExtension: "test")

        #expect(sandbox.makeSettings().values(for: installedExtension) == ["webhook": Self.address])
        let file = sandbox.settingsDirectory.appending(path: "test.encrypted")
        let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
        #expect(attributes[.posixPermissions] as? Int == 0o600)

        manager.uninstall("test")
        #expect(manager.settings.values(for: installedExtension).isEmpty)
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    @Test func updatesCannotReadASecretByChangingTheTypeOfItsSetting() throws {
        let manager = try sandbox.installedManager(.live(settings: [.webhook, .token]))
        try manager.settings.setValue(Self.address, of: .webhook, ofExtension: "test")
        try manager.settings.setValue("s3cret", of: .token, ofExtension: "test")

        let update = InstalledExtension(manifest: .live(settings: Self.readableSettings), directory: sandbox.root)
        #expect(manager.settings.values(for: update).isEmpty)
        #expect(!manager.settings.isComplete(for: update))
    }

    @Test func valuesOfOlderVersionsStayAddressesAndSecrets() throws {
        let saved = ["webhook": Self.address, "token": "s3cret"]
        try writeUnencrypted(saved)

        let settings = sandbox.makeSettings()
        func values(_ declared: [ExtensionManifest.Setting]) -> [String: String] {
            settings.values(for: InstalledExtension(manifest: .live(settings: declared), directory: sandbox.root))
        }
        #expect(values([.webhook, .token]) == saved)
        #expect(values(Self.readableSettings).isEmpty)
    }

    @Test func filesHoldNothingReadable() throws {
        let manager = try sandbox.installedManager(.live(settings: [.webhook, .token]))
        try manager.settings.setValue(Self.address, of: .webhook, ofExtension: "test")
        try manager.settings.setValue("s3cret", of: .token, ofExtension: "test")
        try expectNothingReadable()

        let otherBeacon = ExtensionSettings(
            directory: sandbox.settingsDirectory, keychain: InMemoryEncryptionKeychain()
        )
        #expect(otherBeacon.values(for: try #require(manager.installedExtension(withID: "test"))).isEmpty)
    }

    @Test func unencryptedValuesOfOlderVersionsAreEncryptedAndDeleted() throws {
        let saved = ["webhook": Self.address, "token": "s3cret"]
        try writeUnencrypted(saved)
        let manager = try sandbox.installedManager(.live(settings: [.webhook, .token]))
        let installedExtension = try #require(manager.installedExtension(withID: "test"))
        #expect(manager.settings.values(for: installedExtension) == saved)
        try expectNothingReadable()
        #expect(sandbox.makeSettings().values(for: installedExtension) == saved)
    }

    @Test func valuesSurviveALockedKeychain() throws {
        let saved = ["webhook": Self.address, "token": "s3cret"]
        try writeUnencrypted(saved)
        let installedExtension = InstalledExtension(
            manifest: .live(settings: [.webhook, .token]), directory: sandbox.root
        )
        setLocked(true)
        #expect(sandbox.makeSettings().values(for: installedExtension) == saved)
        setLocked(false)
        #expect(sandbox.makeSettings().values(for: installedExtension) == saved)

        setLocked(true)
        let settings = sandbox.makeSettings()
        #expect(settings.values(for: installedExtension).isEmpty)
        #expect(throws: InMemoryEncryptionKeychain.Locked.self) {
            try settings.setValue("other", of: .token, ofExtension: "test")
        }
        setLocked(false)
        #expect(settings.values(for: installedExtension) == saved)
    }

    private func setLocked(_ isLocked: Bool) {
        sandbox.keychain.state.withLock { $0.isLocked = isLocked }
    }

    private func writeUnencrypted(_ values: [String: String]) throws {
        try FileManager.default.createDirectory(at: sandbox.settingsDirectory, withIntermediateDirectories: true)
        try JSONEncoder().encode(values).write(to: sandbox.settingsDirectory.appending(path: "test.json"))
    }

    private func expectNothingReadable() throws {
        let files = try FileManager.default.contentsOfDirectory(
            at: sandbox.settingsDirectory, includingPropertiesForKeys: nil
        )
        #expect(Set(files.map(\.lastPathComponent)) == ["Key", "test.encrypted"])
        for file in files {
            let data = try Data(contentsOf: file)
            for text in ["webhook", "hook.example.com", "token", "s3cret"] {
                #expect(!data.contains(Data(text.utf8)))
            }
        }
    }

    private static let readableSettings = [
        ExtensionManifest.Setting(id: "webhook", title: "Webhook", type: .text),
        ExtensionManifest.Setting(id: "token", title: "Token", type: .text)
    ]

    @Test func savedDataIsDeletedWithTheExtension() throws {
        let manager = try sandbox.installedManager()
        let storage = manager.storage(ofExtension: "test")
        try storage.save("[1]")
        #expect(storage.load() == "[1]")
        manager.uninstall("test")
        #expect(storage.load() == nil)
        #expect(throws: ExtensionError.self) { try storage.save("[2]") }
        #expect(storage.load() == nil)

        try sandbox.install(.recentItems())
        manager.loadInstalledExtensions()
        try manager.storage(ofExtension: "test").save("[3]")
        #expect(manager.storage(ofExtension: "test").load() == "[3]")
    }

    @Test func optionalSettingsCanStayEmpty() throws {
        let name = ExtensionManifest.Setting(id: "name", title: "Name", type: .text, optional: true)
        let manager = try sandbox.installedManager(.live(settings: [.webhook, name]))
        let installedExtension = try #require(manager.installedExtension(withID: "test"))
        #expect(!manager.settings.isComplete(for: installedExtension))
        try manager.settings.setValue(Self.address, of: .webhook, ofExtension: "test")
        #expect(manager.settings.isComplete(for: installedExtension))

        let model = try SettingsModel(defaults: isolatedDefaults(named: #function), extensions: manager)
        model.openSettings(ofExtension: "test")
        #expect(model.selectedControl != .extensionSetting(id: "name"))
    }

    @Test func commandsOpenTheSettingsUntilTheyAreComplete() throws {
        let manager = try sandbox.installedManager(.live(settings: [.webhook]))
        let model = LauncherModel(defaults: isolatedDefaults(named: #function), extensions: manager)
        var openedSettings: [String] = []
        model.onOpenExtensionSettings = { openedSettings.append($0) }

        model.runExtensionCommand(extensionID: "test", commandID: "run")
        #expect(openedSettings == ["test"])
        #expect(model.commandSession == nil)

        try manager.settings.setValue(Self.address, of: .webhook, ofExtension: "test")
        model.runExtensionCommand(extensionID: "test", commandID: "run")
        #expect(openedSettings == ["test"])
        #expect(model.commandSession?.title == "Run Live")

        model.goBack()
        model.query = "run live"
        try #require(model.selectedResult?.isExtensionCommand == true)
        #expect(model.chooseOption(.openExtensionSettings(id: "test")))
        #expect(openedSettings == ["test", "test"])
    }

    @Test func settingsWindowSavesAndRemovesValues() throws {
        let manager = try sandbox.installedManager(.live(settings: [.webhook, .token]))
        let model = try SettingsModel(defaults: isolatedDefaults(named: #function), extensions: manager)
        model.open(.extensions)
        #expect(model.controls == [.manageExtensions, .extensionSettings(id: "test")])
        model.activate(.extensionSettings(id: "test"))
        #expect(model.openExtension?.id == "test")
        #expect(model.selectedControl == .extensionSetting(id: "webhook"))

        model.type("http://hook.example.com/secret", of: "webhook")
        model.activateSelectedControl()
        #expect(model.savedValue(of: "webhook") == nil)
        #expect(model.settingErrors["webhook"] != nil)
        model.type(Self.address, of: "webhook")
        #expect(model.settingErrors.isEmpty)
        model.activateSelectedControl()
        #expect(model.savedValue(of: "webhook") == Self.address)
        #expect(model.typedValue(of: "webhook").isEmpty)

        #expect(model.selectedControl == .extensionSetting(id: "token"))
        model.type("s3cret", of: "token")
        model.activateSelectedControl()
        #expect(model.savedValue(of: "token") == "s3cret")
        #expect(model.selectedControl == .extensionSetting(id: "token"))

        model.activate(.removeExtensionSetting(id: "webhook"))
        #expect(model.savedValue(of: "webhook") == nil)
        #expect(model.savedValue(of: "token") == "s3cret")

        #expect(model.goBack())
        #expect(model.openExtension == nil)
        #expect(model.selectedControl == .extensionSettings(id: "test"))
        #expect(!model.goBack())
    }

    @Test func extensionsWithNothingToSetHaveNoPage() throws {
        let command = ExtensionManifest.Command(id: "run", title: "Run Live", live: false)
        let manager = try sandbox.installedManager(.live(commands: [command]))
        let model = try SettingsModel(defaults: isolatedDefaults(named: #function), extensions: manager)
        model.openSettings(ofExtension: "test")
        #expect(model.openExtension == nil)
        #expect(model.selectedControl == nil)
        #expect(model.controls == [.manageExtensions])
    }
}
