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
        let manager = try sandbox.installedManager(.live(settings: [.webhook, .token]))
        let installedExtension = try #require(manager.installedExtension(withID: "test"))
        try manager.settings.setValue(Self.address, of: .webhook, ofExtension: "test")
        try manager.settings.setValue("s3cret", of: .token, ofExtension: "test")

        #expect(sandbox.makeSettings().values(for: installedExtension) == ["webhook": Self.address, "token": "s3cret"])
        #expect(try savedFiles().keys.sorted() == ["Key", "test.encrypted", "test.json"])
        for name in ["test.encrypted", "test.json"] {
            let path = sandbox.settingsDirectory.appending(path: name).path
            #expect(try FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? Int == 0o600)
        }

        manager.uninstall("test")
        #expect(manager.settings.values(for: installedExtension).isEmpty)
        #expect(try savedFiles().keys.sorted() == ["Key"])
    }

    @Test func destinationsNameTheServersButNotSecretAddresses() throws {
        let server = ExtensionManifest.Setting(id: "server", title: "Server", type: .url)
        let secretAddress = ExtensionManifest.Setting(id: "secret", title: "Secret", type: .url, secret: true)
        let manager = try sandbox.installedManager(.live(settings: [server, .webhook, secretAddress, .token]))
        #expect(manager.destinations(ofExtension: "test") == ["the address you enter"])
        #expect(manager.destinations(ofExtension: "other").isEmpty)

        try manager.settings.setValue("https://example.com:8443/api", of: server, ofExtension: "test")
        try manager.settings.setValue(Self.address, of: .webhook, ofExtension: "test")
        try manager.settings.setValue(Self.address, of: secretAddress, ofExtension: "test")
        #expect(
            manager.destinations(ofExtension: "test") == [
                "example.com:8443", "hook.example.com", "the secret address you entered"
            ])
    }

    @Test func defaultAddressesAreUsedUntilThePersonEntersAnother() throws {
        let permissions = ExtensionPermissions(servers: ["api.example.com"], request: true)
        let manager = try sandbox.installedManager(.live(settings: [.server], permissions: permissions))
        let installedExtension = try #require(manager.installedExtension(withID: "test"))
        #expect(manager.settings.isComplete(for: installedExtension))
        #expect(manager.settings.values(for: installedExtension) == ["server": "https://api.example.com/v1"])
        #expect(manager.destinations(ofExtension: "test") == ["api.example.com"])

        let model = try SettingsModel(defaults: isolatedDefaults(named: #function), extensions: manager)
        model.openSettings(ofExtension: "test")
        #expect(model.savedValue(of: "server") == nil)

        try manager.settings.setValue(Self.address, of: .server, ofExtension: "test")
        #expect(manager.settings.values(for: installedExtension) == ["server": Self.address])
        #expect(model.savedValue(of: "server") == Self.address)

        try manager.settings.setValue(nil, of: .server, ofExtension: "test")
        #expect(manager.settings.values(for: installedExtension) == ["server": "https://api.example.com/v1"])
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
        try writeReadable(saved)

        let settings = sandbox.makeSettings()
        func values(_ declared: [ExtensionManifest.Setting]) -> [String: String] {
            settings.values(for: InstalledExtension(manifest: .live(settings: declared), directory: sandbox.root))
        }
        #expect(values([.webhook, .token]) == saved)
        #expect(values(Self.readableSettings).isEmpty)
    }

    @Test func onlySecretSettingsAreEncrypted() throws {
        let manager = try sandbox.installedManager(.live(settings: [.webhook, .token]))
        try manager.settings.setValue(Self.address, of: .webhook, ofExtension: "test")
        try manager.settings.setValue("s3cret", of: .token, ofExtension: "test")
        #expect(try isReadable("hook.example.com"))
        #expect(try !isReadable("s3cret"))

        let otherBeacon = ExtensionSettings(
            directory: sandbox.settingsDirectory, keychain: InMemoryEncryptionKeychain()
        )
        let installedExtension = try #require(manager.installedExtension(withID: "test"))
        #expect(otherBeacon.values(for: installedExtension) == ["webhook": Self.address])
    }

    @Test func extensionsCanMarkAnAddressAsSecret() throws {
        let manager = try sandbox.installedManager(.live(settings: [Self.secretWebhook]))
        try manager.settings.setValue(Self.address, of: Self.secretWebhook, ofExtension: "test")
        #expect(try !isReadable("hook.example.com"))
        let installedExtension = try #require(manager.installedExtension(withID: "test"))
        #expect(sandbox.makeSettings().values(for: installedExtension) == ["webhook": Self.address])
    }

    @Test func secretsOfOlderVersionsAreEncryptedWhenTheirExtensionIsLoaded() throws {
        try writeReadable(["webhook": Self.address, "token": "s3cret", "removed": "0ld", "live trigger": "returnKey"])
        let manager = try sandbox.installedManager(.live(settings: [.webhook, .token]))
        let installedExtension = try #require(manager.installedExtension(withID: "test"))
        let saved = ["webhook": Self.address, "token": "s3cret"]
        #expect(manager.settings.values(for: installedExtension) == saved)
        #expect(sandbox.makeSettings().values(for: installedExtension) == saved)
        #expect(sandbox.makeSettings().trigger(ofExtension: "test") == .returnKey)
        #expect(try isReadable("hook.example.com"))
        #expect(try !isReadable("s3cret"))
        #expect(try !isReadable("0ld"))

        try sandbox.install(.live(settings: [Self.secretWebhook, .token]))
        manager.loadInstalledExtensions()
        #expect(try !isReadable("hook.example.com"))
        #expect(manager.settings.values(for: installedExtension) == saved)
    }

    @Test func secretsSurviveALockedKeychain() throws {
        let saved = ["webhook": Self.address, "token": "s3cret"]
        try writeReadable(saved)
        setLocked(true)
        let manager = try sandbox.installedManager(.live(settings: [.webhook, .token]))
        let installedExtension = try #require(manager.installedExtension(withID: "test"))
        #expect(manager.settings.values(for: installedExtension) == saved)
        #expect(try isReadable("s3cret"))
        setLocked(false)
        manager.loadInstalledExtensions()
        #expect(try !isReadable("s3cret"))

        setLocked(true)
        let settings = sandbox.makeSettings()
        #expect(settings.values(for: installedExtension) == ["webhook": Self.address])
        #expect(throws: InMemoryEncryptionKeychain.Locked.self) {
            try settings.setValue("other", of: .token, ofExtension: "test")
        }
        try settings.setValue("https://other.example.com", of: .webhook, ofExtension: "test")
        setLocked(false)
        #expect(settings.values(for: installedExtension) == ["webhook": "https://other.example.com", "token": "s3cret"])
    }

    private func setLocked(_ isLocked: Bool) {
        sandbox.keychain.state.withLock { $0.isLocked = isLocked }
    }

    private func writeReadable(_ values: [String: String]) throws {
        try FileManager.default.createDirectory(at: sandbox.settingsDirectory, withIntermediateDirectories: true)
        try JSONEncoder().encode(values).write(to: sandbox.settingsDirectory.appending(path: "test.json"))
    }

    private func savedFiles() throws -> [String: Data] {
        let names = try FileManager.default.contentsOfDirectory(atPath: sandbox.settingsDirectory.path)
        return try Dictionary(
            uniqueKeysWithValues: names.map { name in
                (name, try Data(contentsOf: sandbox.settingsDirectory.appending(path: name)))
            })
    }

    private func isReadable(_ text: String) throws -> Bool {
        try savedFiles().values.contains { $0.contains(Data(text.utf8)) }
    }

    private static let secretWebhook = ExtensionManifest.Setting(
        id: "webhook", title: "Webhook", type: .url, secret: true
    )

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
