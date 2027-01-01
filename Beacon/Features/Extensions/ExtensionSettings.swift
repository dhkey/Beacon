import Foundation
import Observation

/// What makes a live command run for the typed text.
enum LiveCommandTrigger: String, CaseIterable, Identifiable {
    case pause
    case returnKey

    var id: Self { self }

    var displayName: String {
        switch self {
        case .pause: "After a pause"
        case .returnKey: "On Return"
        }
    }
}

/// Remembers what the person entered in the settings of each extension. The values of secret settings are encrypted with
/// a key that the keychain gives only to Beacon.
@MainActor
@Observable
final class ExtensionSettings {
    /// Has a space, so no setting of an extension can have the same identifier.
    static let triggerID = "live trigger"

    /// The key of the type that a setting had when its value was saved. Has a space for the same reason.
    private static func typeID(of settingID: String) -> String { "type \(settingID)" }

    private enum FileExtension {
        static let readable = "json"
        static let encrypted = "encrypted"
    }

    /// A debug build is another application to the keychain, so it could not read the files of the released Beacon.
    nonisolated static var defaultDirectory: URL {
        #if DEBUG
        URL.applicationSupportDirectory.appending(path: "Beacon/Debug/ExtensionSettings", directoryHint: .isDirectory)
        #else
        URL.applicationSupportDirectory.appending(path: "Beacon/ExtensionSettings", directoryHint: .isDirectory)
        #endif
    }

    private var values: [String: [String: String]] = [:]
    private var secrets: [String: [String: String]] = [:]
    @ObservationIgnored private var hasLoadedSecrets = false
    private let directory: URL
    private let key: EncryptionKey

    init(directory: URL, keychain: EncryptionKeychain) {
        self.directory = directory
        key = EncryptionKey(idURL: directory.appending(path: "Key"), keychain: keychain)
        for file in files(FileExtension.readable) {
            values[file.deletingPathExtension().lastPathComponent] = (try? Data(contentsOf: file)).flatMap(Self.decode)
        }
        try? loadSecretsIfNeeded()
    }

    /// Throws while the keychain is locked. The files stay as they are then.
    private func loadSecretsIfNeeded() throws {
        guard !hasLoadedSecrets else { return }
        let files = files(FileExtension.encrypted)
        if !files.isEmpty {
            _ = try key.load()
        }
        hasLoadedSecrets = true
        for file in files {
            secrets[file.deletingPathExtension().lastPathComponent] = (try? Data(contentsOf: file))
                .flatMap { key.open($0, ofFileNamed: file.lastPathComponent) }
                .flatMap(Self.decode)
        }
    }

    private func files(_ fileExtension: String) -> [URL] {
        let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        return (files ?? []).filter { $0.pathExtension == fileExtension }
    }

    private static func decode(_ data: Data) -> [String: String]? {
        try? JSONDecoder().decode([String: String].self, from: data)
    }

    /// Beacon 1.16 and earlier encrypted nothing, and an update can make a setting secret. Values of settings that the
    /// extension no longer has could be secrets too.
    func encryptSecrets(of installedExtension: InstalledExtension) {
        let id = installedExtension.id
        let readableIDs = installedExtension.settings.filter { !$0.isSecret }.map(\.id)
        let exposed = (values[id] ?? [:]).filter { !$0.key.contains(" ") && !readableIDs.contains($0.key) }
        guard !exposed.isEmpty, (try? loadSecretsIfNeeded()) != nil else { return }
        try? save(
            (values[id] ?? [:]).filter { exposed[$0.key] == nil },
            secrets: (secrets[id] ?? [:]).merging(exposed) { $1 },
            ofExtension: id
        )
    }

    func handOver(to update: Updater.VerifiedUpdate) {
        try? loadSecretsIfNeeded()
        try? key.handOver { try EncryptionKeyHandover.send($0, to: update) }
    }

    func values(for installedExtension: InstalledExtension) -> [String: String] {
        installedExtension.settings.reduce(into: savedValues(for: installedExtension)) { values, setting in
            values[setting.id] = values[setting.id] ?? setting.default
        }
    }

    /// The saved values by setting. Leaves out values that were saved for another type: scripts read `text` settings,
    /// so an update could otherwise turn a secret into one and read it.
    func savedValues(for installedExtension: InstalledExtension) -> [String: String] {
        try? loadSecretsIfNeeded()
        let readable = values[installedExtension.id] ?? [:]
        let secrets = secrets[installedExtension.id] ?? [:]
        return installedExtension.settings.reduce(into: [:]) { values, setting in
            let (first, second) = setting.isSecret ? (secrets, readable) : (readable, secrets)
            guard let value = first[setting.id] ?? second[setting.id],
                Self.type(of: value, savedAs: readable[Self.typeID(of: setting.id)]) == setting.type
            else { return }
            values[setting.id] = Self.value(from: value, for: setting.type)
        }
    }

    /// Older versions saved no types and had only addresses and secrets.
    private static func type(of value: String, savedAs name: String?) -> ExtensionManifest.Setting.Kind? {
        guard let name else { return self.value(from: value, for: .url) == nil ? .secret : .url }
        return ExtensionManifest.Setting.Kind(rawValue: name)
    }

    func isComplete(for installedExtension: InstalledExtension) -> Bool {
        let values = values(for: installedExtension)
        return installedExtension.settings.allSatisfy { !$0.isRequired || values[$0.id] != nil }
    }

    func trigger(ofExtension extensionID: String) -> LiveCommandTrigger {
        values[extensionID]?[Self.triggerID].flatMap(LiveCommandTrigger.init) ?? .pause
    }

    func setTrigger(_ trigger: LiveCommandTrigger, ofExtension extensionID: String) throws {
        var readable = values[extensionID] ?? [:]
        readable[Self.triggerID] = trigger.rawValue
        try save(readable, secrets: secrets[extensionID] ?? [:], ofExtension: extensionID)
    }

    /// Saves the value, or removes the saved one when it is `nil`.
    func setValue(
        _ value: String?, of setting: ExtensionManifest.Setting, ofExtension extensionID: String
    ) throws {
        do {
            try loadSecretsIfNeeded()
        } catch  where !setting.isSecret {}
        var readable = values[extensionID] ?? [:]
        var secrets = secrets[extensionID] ?? [:]
        readable[setting.id] = setting.isSecret ? nil : value
        secrets[setting.id] = setting.isSecret ? value : nil
        readable[Self.typeID(of: setting.id)] = value.map { _ in setting.type.rawValue }
        try save(readable, secrets: secrets, ofExtension: extensionID)
    }

    /// Saves the secrets first, so none is lost when one of the files cannot be written.
    private func save(
        _ readable: [String: String], secrets hidden: [String: String], ofExtension extensionID: String
    ) throws {
        if hidden != secrets[extensionID] ?? [:] {
            let file = file(ofExtension: extensionID, FileExtension.encrypted)
            try write(hidden, to: file) { try key.seal($0, forFileNamed: file.lastPathComponent) }
            secrets[extensionID] = hidden
        }
        if readable != values[extensionID] ?? [:] {
            try write(readable, to: file(ofExtension: extensionID, FileExtension.readable)) { $0 }
            values[extensionID] = readable
        }
    }

    private func write(_ values: [String: String], to file: URL, encoding: (Data) throws -> Data) throws {
        let fileManager = FileManager.default
        try fileManager.createDirectory(
            at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]
        )
        try encoding(JSONEncoder().encode(values)).write(to: file, options: .atomic)
        try fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }

    func removeAll(ofExtension extensionID: String) {
        for fileExtension in [FileExtension.readable, FileExtension.encrypted] {
            try? FileManager.default.removeItem(at: file(ofExtension: extensionID, fileExtension))
        }
        values[extensionID] = nil
        secrets[extensionID] = nil
    }

    private func file(ofExtension extensionID: String, _ fileExtension: String) -> URL {
        directory.appending(path: "\(extensionID).\(fileExtension)")
    }

    /// The typed text without spaces around it, or `nil` if the setting cannot have it.
    nonisolated static func value(from text: String, for type: ExtensionManifest.Setting.Kind) -> String? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        switch type {
        case .url:
            guard let url = URL(string: text),
                url.scheme?.lowercased() == "https",
                url.host()?.contains(".") == true,
                url.user == nil, url.password == nil
            else { return nil }
            return url.absoluteString
        case .secret:
            // Anything else, such as a line break, could add another header.
            let isPrintable = text.utf8.allSatisfy { (0x20...0x7e).contains($0) }
            return (1...512).contains(text.count) && isPrintable ? text : nil
        case .text:
            let hasControlCharacters = text.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) }
            return (1...512).contains(text.count) && !hasControlCharacters ? text : nil
        }
    }
}
