import Foundation
import ServiceManagement

@MainActor
struct AppDependencies {
    let appearance: AppearanceSettings
    let shortcuts: ShortcutSettings
    let applications: ApplicationIndex
    let clipboardHistory: ClipboardHistory
    let vault: Vault
    let terminal: TerminalSession
    let extensions: ExtensionManager
    let updater: Updater
    let loginItem: LoginItem
    let setup: SetupModel
    let launcher: LauncherModel

    /// Named after the clipboard history, whose key was the first one in the keychain.
    nonisolated static var keychainService: String {
        #if DEBUG
        "com.dhkey.Beacon.ClipboardHistory.Debug"
        #else
        "com.dhkey.Beacon.ClipboardHistory"
        #endif
    }

    nonisolated static var dataDirectory: URL {
        URL.applicationSupportDirectory.appending(path: directoryName, directoryHint: .isDirectory)
    }

    nonisolated static var temporaryDirectory: URL {
        URL.temporaryDirectory.appending(path: directoryName, directoryHint: .isDirectory)
    }

    nonisolated private static var directoryName: String {
        #if DEBUG
        "Beacon/Debug"
        #else
        "Beacon"
        #endif
    }

    init(
        defaults: UserDefaults = .standard,
        dataDirectory: URL = Self.dataDirectory,
        temporaryDirectory: URL = Self.temporaryDirectory,
        keychain: EncryptionKeychain = SystemEncryptionKeychain(service: keychainService),
        extensionsDirectory: URL = ExtensionManager.defaultDirectory,
        extensionSettingsDirectory: URL = ExtensionSettings.defaultDirectory,
        loginService: LoginService = SMAppService.mainApp
    ) {
        let workspace = SystemWorkspace()
        appearance = AppearanceSettings(defaults: defaults)
        shortcuts = ShortcutSettings(defaults: defaults)
        applications = ApplicationIndex()
        let clipboardStore = ClipboardStore(directory: dataDirectory, keychain: keychain)
        clipboardHistory = ClipboardHistory(store: clipboardStore, defaults: defaults)
        let vaultStore = VaultStore(
            directory: dataDirectory, temporaryDirectory: temporaryDirectory, keychain: keychain)
        vault = Vault(store: vaultStore)
        terminal = TerminalSession()
        let extensionSettings = ExtensionSettings(directory: extensionSettingsDirectory, keychain: keychain)
        extensions = ExtensionManager(directory: extensionsDirectory, settings: extensionSettings)
        updater = Updater(defaults: defaults)
        updater.onWillInstallUpdate = vaultStore.checkKeyAccess
        updater.onDidInstallUpdate = { update in
            clipboardStore.handOver(to: update)
            vaultStore.handOver(to: update)
            extensionSettings.handOver(to: update)
        }
        loginItem = LoginItem(service: loginService)
        setup = SetupModel(
            clipboardHistory: clipboardHistory,
            updater: updater,
            loginItem: loginItem,
            defaults: defaults
        )
        launcher = LauncherModel(
            favorites: FavoritesStore(defaults: defaults),
            applications: applications,
            calculations: CalculationSearch(exchangeRates: ExchangeRates()),
            clipboardHistory: clipboardHistory,
            vault: vault,
            terminal: terminal,
            savedCommands: SavedCommandsStore(defaults: defaults),
            extensions: extensions,
            updater: updater,
            workspace: workspace
        )
    }
}

extension AppDependencies {
    static var preview: AppDependencies {
        AppDependencies(defaults: UserDefaults(suiteName: "BeaconPreview")!)
    }

    static func forCurrentProcess() -> AppDependencies {
        #if DEBUG
        let environment = ProcessInfo.processInfo.environment
        if environment["BEACON_UI_TESTING"] == "1" {
            return uiTesting(environment: environment)
        }
        #endif
        return AppDependencies()
    }

    #if DEBUG
    private static func uiTesting(environment: [String: String]) -> AppDependencies {
        let suiteName = "BeaconUITests"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defaults.set(environment["BEACON_UI_TEST_FIRST_LAUNCH"] != "1", forKey: SetupModel.isFinishedKey)
        if let favoriteIDs = environment["BEACON_UI_TEST_FAVORITE_IDS"] {
            defaults.set(favoriteIDs.split(separator: "\n").map(String.init), forKey: FavoritesStore.key)
        }

        let temporaryDirectory = FileManager.default.temporaryDirectory
            .appending(path: "BeaconUITests-\(UUID().uuidString)", directoryHint: .isDirectory)
        return AppDependencies(
            defaults: defaults,
            dataDirectory: temporaryDirectory,
            temporaryDirectory: temporaryDirectory.appending(path: "Temporary", directoryHint: .isDirectory),
            keychain: InMemoryEncryptionKeychain(),
            extensionsDirectory: environment["BEACON_UI_TEST_EXTENSIONS_DIRECTORY"]
                .map { URL(filePath: $0, directoryHint: .isDirectory) }
                ?? temporaryDirectory.appending(path: "Extensions", directoryHint: .isDirectory),
            extensionSettingsDirectory: temporaryDirectory.appending(
                path: "ExtensionSettings", directoryHint: .isDirectory),
            loginService: InMemoryLoginService()
        )
    }

    private final class InMemoryLoginService: LoginService {
        private(set) var status = SMAppService.Status.notRegistered

        func register() {
            status = .enabled
        }

        func unregister() {
            status = .notRegistered
        }
    }
    #endif
}

extension SettingsView {
    init(dependencies: AppDependencies, onClose: @escaping () -> Void) {
        self.init(
            model: SettingsModel(
                appearance: dependencies.appearance,
                shortcuts: dependencies.shortcuts,
                clipboardHistory: dependencies.clipboardHistory,
                extensions: dependencies.extensions,
                updater: dependencies.updater,
                loginItem: dependencies.loginItem,
                onManageExtensions: dependencies.launcher.presentExtensions,
                onInstallUpdate: dependencies.launcher.installUpdate
            ),
            onClose: onClose
        )
    }
}
