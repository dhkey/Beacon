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

/// Remembers what the person entered in the settings of each extension. The addresses and secrets work like
/// passwords, so only the person's own account can read the files.
@MainActor
@Observable
final class ExtensionSettings {
    /// Has a space, so no setting of an extension can have the same identifier.
    static let triggerID = "live trigger"

    /// The key of the type that a setting had when its value was saved. Has a space for the same reason.
    private static func typeID(of settingID: String) -> String { "type \(settingID)" }

    private var values: [String: [String: String]] = [:]
    private let directory: URL

    init(directory: URL) {
        self.directory = directory
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        for file in files where file.pathExtension == "json" {
            guard let data = try? Data(contentsOf: file),
                  let saved = try? JSONDecoder().decode([String: String].self, from: data) else { continue }
            values[file.deletingPathExtension().lastPathComponent] = saved
        }
    }

    /// The saved values by setting. Leaves out values that were saved for another type: scripts read `text` settings,
    /// so an update could otherwise turn a secret into one and read it.
    func values(for installedExtension: InstalledExtension) -> [String: String] {
        let saved = values[installedExtension.id] ?? [:]
        return installedExtension.settings.reduce(into: [:]) { values, setting in
            guard let value = saved[setting.id],
                  Self.type(of: value, savedAs: saved[Self.typeID(of: setting.id)]) == setting.type else { return }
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
        try save([Self.triggerID: trigger.rawValue], ofExtension: extensionID)
    }

    /// Saves the value, or removes the saved one when it is `nil`.
    func setValue(
        _ value: String?, of setting: ExtensionManifest.Setting, ofExtension extensionID: String
    ) throws {
        try save(
            [setting.id: value, Self.typeID(of: setting.id): value.map { _ in setting.type.rawValue }],
            ofExtension: extensionID
        )
    }

    private func save(_ changes: [String: String?], ofExtension extensionID: String) throws {
        var saved = values[extensionID] ?? [:]
        for (key, value) in changes {
            saved[key] = value
        }

        let fileManager = FileManager.default
        try fileManager.createDirectory(
            at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]
        )
        let file = file(ofExtension: extensionID)
        try JSONEncoder().encode(saved).write(to: file, options: .atomic)
        try fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        values[extensionID] = saved
    }

    func removeAll(ofExtension extensionID: String) {
        try? FileManager.default.removeItem(at: file(ofExtension: extensionID))
        values[extensionID] = nil
    }

    private func file(ofExtension extensionID: String) -> URL {
        directory.appending(path: "\(extensionID).json")
    }

    /// The typed text without spaces around it, or `nil` if the setting cannot have it.
    static func value(from text: String, for type: ExtensionManifest.Setting.Kind) -> String? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        switch type {
        case .url:
            guard let url = URL(string: text),
                  url.scheme?.lowercased() == "https",
                  url.host()?.contains(".") == true,
                  url.user == nil, url.password == nil else { return nil }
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
