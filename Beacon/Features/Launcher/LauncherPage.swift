import AppKit

enum LauncherPage {
    case home
    case extensionCommand(ExtensionCommandSession)
    case extensions
    case clipboardHistory
    case vault
    case vaultItemName(VaultItem)
    case terminal(TerminalSession)
    case newSavedCommand
}

extension LauncherPage {
    struct Chip {
        let title: String
        var icon: NSImage?
        let symbolName: String
        let accessibilityLabel: String
        let accessibilityIdentifier: String
    }

    var chip: Chip? {
        switch self {
        case .home:
            nil
        case .extensionCommand(let session):
            Chip(
                title: session.title,
                icon: session.icon,
                symbolName: session.symbolName,
                accessibilityLabel: "\(session.title), \(session.extensionName). Back to all results",
                accessibilityIdentifier: "extensionCommandChip"
            )
        case .extensions:
            Chip(
                title: "Extensions",
                symbolName: ExtensionResults.defaultSymbolName,
                accessibilityLabel: "Extensions. Back to all results",
                accessibilityIdentifier: "extensionsPageChip"
            )
        case .clipboardHistory:
            Chip(
                title: "Clipboard History",
                symbolName: "doc.on.clipboard.fill",
                accessibilityLabel: "Clipboard History. Back to all results",
                accessibilityIdentifier: "clipboardHistoryChip"
            )
        case .vault:
            Chip(
                title: "Vault",
                symbolName: "archivebox.fill",
                accessibilityLabel: "Vault. Back to all results",
                accessibilityIdentifier: "vaultChip"
            )
        case .vaultItemName:
            Chip(
                title: "Rename",
                symbolName: "pencil",
                accessibilityLabel: "Rename. Back to the vault",
                accessibilityIdentifier: "vaultItemNameChip"
            )
        case .terminal(let session):
            Chip(
                title: session.directoryName,
                symbolName: "terminal.fill",
                accessibilityLabel: "Terminal in \(session.directoryPath). Back to all results",
                accessibilityIdentifier: "terminalChip"
            )
        case .newSavedCommand:
            Chip(
                title: "Save Command",
                symbolName: "terminal.fill",
                accessibilityLabel: "Save Command. Back to all results",
                accessibilityIdentifier: "newCommandChip"
            )
        }
    }

    var searchPlaceholder: String {
        switch self {
        case .home: "Search apps and commands"
        case .extensionCommand(let session): session.placeholder
        case .extensions: "Search extensions"
        case .clipboardHistory: "Search clipboard history"
        case .vault: "Search the vault"
        case .vaultItemName(let item): "New name for \(item.name)"
        case .terminal: ""
        case .newSavedCommand: "Command to save, such as git pull"
        }
    }
}
