import Foundation

nonisolated struct ExtensionIcon: Codable, Hashable, Sendable {
    var app: String?
    var file: String?
    var symbol: String?
}

nonisolated struct ExtensionManifest: Codable, Hashable, Sendable {
    struct Command: Codable, Hashable, Sendable {
        let id: String
        let title: String
        var subtitle: String?
        var placeholder: String?
        /// Whether the command runs again for the text typed so far, instead of Beacon filtering its items.
        var live: Bool?
        /// The seconds without typing after which a live command runs.
        var liveDelay: Double?
        /// Whether the command stays as it is when the person closes the launcher, until they use one of its results.
        var resumable: Bool?
    }

    /// Something the person enters on the extension's page in Beacon Settings.
    struct Setting: Codable, Hashable, Identifiable, Sendable {
        enum Kind: String, Codable, Sendable {
            /// An https address that the extension may send data to.
            case url
            /// Text such as a password that Beacon sends in a header of every request.
            case secret
            case text
        }

        let id: String
        let title: String
        var description: String?
        let type: Kind
        /// The name of the header that has the secret.
        var header: String?
        /// The authentication scheme that goes before the secret in the header, such as `Bearer`.
        var scheme: String?
        var optional: Bool?
        /// Whether an address works like a password, as those of many webhooks do.
        var secret: Bool?
        var `default`: String?

        /// Beacon encrypts secret values and does not show them again.
        var isSecret: Bool { type == .secret || secret == true }

        var isRequired: Bool { optional != true && `default` == nil }

        func headerValue(for secret: String) -> String {
            scheme.map { "\($0) \(secret)" } ?? secret
        }
    }

    let id: String
    let name: String
    let description: String
    let version: String
    var author: String?
    var icon: ExtensionIcon?
    let main: String
    let commands: [Command]
    var settings: [Setting]?
    var permissions: ExtensionPermissions?

    func validate() throws {
        guard Self.isValidIdentifier(id) else {
            throw ExtensionError.invalidManifest("“\(id)” is not a valid extension identifier.")
        }
        guard !main.isEmpty,
            !main.hasPrefix("."),
            !main.contains("/"),
            main.hasSuffix(".js")
        else {
            throw ExtensionError.invalidManifest("“\(main)” is not a valid script file name.")
        }
        try validateCommands()
        try validateSettings()
        try permissions?.validate()
    }

    private func validateCommands() throws {
        guard !commands.isEmpty else {
            throw ExtensionError.invalidManifest("The extension does not declare any commands.")
        }
        for command in commands where !Self.isValidIdentifier(command.id) {
            throw ExtensionError.invalidManifest("“\(command.id)” is not a valid command identifier.")
        }
        for command in commands {
            guard let delay = command.liveDelay else { continue }
            guard command.live == true, (0.3...5).contains(delay) else {
                throw ExtensionError.invalidManifest("The delay of “\(command.id)” is not valid.")
            }
        }
    }

    private func validateSettings() throws {
        let settings = settings ?? []
        guard settings.count <= 10,
            settings.allSatisfy({ Self.isValidIdentifier($0.id) }),
            Set(settings.map(\.id)).count == settings.count,
            settings.allSatisfy({ ($0.type == .secret) == ($0.header.map(Self.isValidHeader) ?? false) }),
            settings.allSatisfy({ $0.scheme == nil || $0.type == .secret }),
            settings.allSatisfy({ $0.secret == nil || $0.type == .url }),
            settings.compactMap(\.scheme).allSatisfy(Self.isValidToken)
        else {
            throw ExtensionError.invalidManifest("The settings are not valid.")
        }
        let defaultHosts = try settings.compactMap { setting in
            try setting.default.map { try Self.host(of: $0, for: setting) }
        }
        guard Set(defaultHosts) == Set(permissions?.servers ?? []) else {
            throw ExtensionError.invalidManifest(
                "The permissions must name the servers of the default addresses, and no others.")
        }
        let hasAddress = settings.contains { $0.type == .url }
        let usesAddresses = permissions?.usesAddresses ?? false
        let hasSecret = settings.contains { $0.type == .secret }
        guard usesAddresses == hasAddress, hasAddress || !hasSecret else {
            throw ExtensionError.invalidManifest(
                "Secrets need an address, and an address and the permission to send data or requests need each other.")
        }
    }

    private static func host(of address: String, for setting: Setting) throws -> String {
        guard setting.type == .url, !setting.isSecret,
            ExtensionSettings.value(from: address, for: .url) == address,
            let url = URL(string: address), url.port == nil, let host = url.host()
        else {
            throw ExtensionError.invalidManifest("The default of “\(setting.id)” is not valid.")
        }
        return host
    }

    private static func isValidHeader(_ name: String) -> Bool {
        let reserved = ["connection", "content-length", "content-type", "host", "transfer-encoding"]
        return isValidToken(name) && !reserved.contains(name.lowercased())
    }

    private static func isValidToken(_ name: String) -> Bool {
        (1...50).contains(name.count)
            && name.unicodeScalars.allSatisfy {
                $0.isASCII && ($0.properties.isAlphabetic || $0 == "-" || ("0"..."9").contains($0))
            }
    }

    static func isValidIdentifier(_ value: String) -> Bool {
        guard let first = value.unicodeScalars.first, first != "-" else { return false }
        return value.unicodeScalars.allSatisfy { scalar in
            ("a"..."z").contains(scalar) || ("0"..."9").contains(scalar) || scalar == "-"
        }
    }
}

nonisolated struct ExtensionCatalog: Decodable, Sendable {
    struct Entry: Decodable, Hashable, Identifiable, Sendable {
        let id: String
        let name: String
        let description: String
        let version: String
        var icon: ExtensionIcon?
        var permissions: ExtensionPermissions?
        var sha256: Digests?
    }

    struct Digests: Decodable, Hashable, Sendable {
        let manifest: String
        let main: String
    }

    let extensions: [Entry]
}

nonisolated struct InstalledExtension: Hashable, Identifiable, Sendable {
    let manifest: ExtensionManifest
    let directory: URL

    var id: String { manifest.id }
    var settings: [ExtensionManifest.Setting] { manifest.settings ?? [] }
    var permissions: ExtensionPermissions { manifest.permissions ?? ExtensionPermissions() }
    var hasLiveCommands: Bool { manifest.commands.contains { $0.live == true } }
    var hasSettingsPage: Bool { !settings.isEmpty || hasLiveCommands }
    var scriptURL: URL { directory.appending(path: manifest.main) }
}
