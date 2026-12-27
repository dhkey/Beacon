import Foundation
@testable import Beacon

extension ExtensionManager {
    /// Keeps the settings next to the folder of the extensions, with a key that only the test has.
    convenience init(
        directory: URL = FileManager.default.temporaryDirectory
            .appending(path: "BeaconTests-\(UUID().uuidString)/Extensions", directoryHint: .isDirectory),
        repositoryURL: URL = ExtensionManager.repositoryURL
    ) {
        let settingsDirectory = directory.deletingLastPathComponent().appending(path: "ExtensionSettings")
        self.init(
            directory: directory,
            settings: ExtensionSettings(directory: settingsDirectory, keychain: InMemoryEncryptionKeychain()),
            repositoryURL: repositoryURL
        )
    }
}
