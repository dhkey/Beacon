import AppKit
@testable import Beacon

extension Vault {
    static func isolated(
        directory: URL = FileManager.default.temporaryDirectory.appending(path: "BeaconTests-\(UUID().uuidString)"),
        keychain: EncryptionKeychain = InMemoryEncryptionKeychain(),
        pasteboard: NSPasteboard = .withUniqueName()
    ) -> Vault {
        Vault(
            store: VaultStore(
                directory: directory,
                temporaryDirectory: directory.appending(path: "Temporary"),
                keychain: keychain
            ),
            pasteboard: pasteboard
        )
    }
}
