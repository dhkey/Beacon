import AppKit
@testable import Beacon

extension ClipboardHistory {
    convenience init(
        defaults: UserDefaults,
        pasteboard: NSPasteboard = NSPasteboard(name: NSPasteboard.Name("BeaconTests.\(UUID().uuidString)"))
    ) {
        self.init(
            store: ClipboardStore(
                directory: FileManager.default.temporaryDirectory.appending(path: "BeaconTests-\(UUID().uuidString)"),
                keychain: InMemoryEncryptionKeychain()
            ),
            pasteboard: pasteboard,
            defaults: defaults
        )
    }
}
