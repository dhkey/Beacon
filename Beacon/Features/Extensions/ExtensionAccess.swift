import Foundation

nonisolated struct ExtensionAccess: Sendable {
    let permissions: ExtensionPermissions
    var homeDirectory = FileManager.default.homeDirectoryForCurrentUser

    /// Symbolic links are resolved first, so neither a link nor `..` leads out of the declared paths.
    func readablePath(_ path: String) throws -> String? {
        guard let resolvedPath = Self.resolve(expandingTilde(in: path)) else { return nil }
        let isDeclared = permissions.read.contains { declaredPath in
            guard let root = Self.resolve(expandingTilde(in: declaredPath)) else { return false }
            return resolvedPath == root || resolvedPath.hasPrefix(root + "/")
        }
        guard isDeclared, !ExtensionPermissions.containsPrivateData(resolvedPath) else {
            throw ExtensionError.notPermitted("read “\(path)”")
        }
        return resolvedPath
    }

    func validate(_ action: ExtensionAction, title: String) throws {
        // Pasted text can run in a terminal, so the person has to see it first.
        if case .paste(let text) = action, text != title {
            throw ExtensionError.notPermitted("paste text that it does not show")
        }
        try validate(action)
    }

    func validate(_ action: ExtensionAction) throws {
        guard case .open(let target, let application) = action else { return }
        guard let url = ExtensionAction.url(forTarget: target) else {
            throw ExtensionError.notPermitted("open an item without a valid path or address")
        }
        guard url.isFileURL else {
            return try validateAddress(url, target: target, application: application)
        }

        if let application {
            guard ExtensionPermissions.isAllowedApplication(application),
                permissions.applications.contains(application)
            else {
                throw ExtensionError.notPermitted("open items in “\(application)”")
            }
        } else {
            // The default application of a file can run it, as with applications and shell scripts.
            // Packages are folders too, so they are ruled out separately.
            let values = try? url.resolvingSymlinksInPath().resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
            guard values?.isDirectory == true, values?.isPackage == false else {
                throw ExtensionError.notPermitted("open “\(target)” without naming an application")
            }
        }
    }

    /// Any part of an address can carry data to its host, so only declared hosts are opened. Other schemes are
    /// refused because applications use them to run commands.
    private func validateAddress(_ url: URL, target: String, application: String?) throws {
        guard application == nil,
            url.scheme?.lowercased() == "https",
            url.user == nil, url.password == nil, url.port == nil,
            let host = url.host()?.lowercased(),
            permissions.hosts.contains(host)
        else {
            throw ExtensionError.notPermitted("open “\(target.prefix(100))”")
        }
    }

    /// The path stays below the address that the person entered. Everything that could change the meaning of the address
    /// is encoded, and `..` is refused because servers resolve it.
    static func address(_ address: URL, path: String, query: [String: String]) throws -> URL {
        guard !path.isEmpty || !query.isEmpty else { return address }
        let names = path.isEmpty ? [] : path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard names.allSatisfy({ !["", ".", ".."].contains($0) }),
            var components = URLComponents(url: address, resolvingAgainstBaseURL: false)
        else {
            throw ExtensionError.notPermitted("send data to “\(path.prefix(100))”")
        }
        if !names.isEmpty {
            let root = components.percentEncodedPath
            components.percentEncodedPath =
                (root.hasSuffix("/") ? String(root.dropLast()) : root)
                + names.map { "/" + encoded($0) }.joined()
        }
        if !query.isEmpty {
            let items = query.sorted { $0.key < $1.key }.map {
                URLQueryItem(name: encoded($0.key), value: encoded($0.value))
            }
            components.percentEncodedQueryItems = (components.percentEncodedQueryItems ?? []) + items
        }
        guard let url = components.url else {
            throw ExtensionError.notPermitted("send data to “\(path.prefix(100))”")
        }
        return url
    }

    private static func encoded(_ text: String) -> String {
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return text.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
    }

    func expandingTilde(in path: String) -> String {
        Self.expandingTilde(in: path, homeDirectory: homeDirectory)
    }

    static func expandingTilde(
        in path: String,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> String {
        guard path == "~" || path.hasPrefix("~/") else { return path }
        return homeDirectory.path + path.dropFirst()
    }

    private static func resolve(_ path: String) -> String? {
        guard path.hasPrefix("/"), !path.contains("\0"), let resolvedPath = realpath(path, nil) else { return nil }
        defer { free(resolvedPath) }
        return String(cString: resolvedPath)
    }
}
