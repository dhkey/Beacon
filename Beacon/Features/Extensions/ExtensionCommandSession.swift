import AppKit

struct ExtensionCommandSession: Identifiable {
    struct PreviousPage {
        let items: [LauncherResult]
        let query: String
    }

    private(set) var id = UUID()
    let installedExtension: InstalledExtension
    let commandID: String
    let isLive: Bool
    let liveDelay: Duration
    let isResumable: Bool
    let extensionName: String
    let title: String
    let placeholder: String
    let icon: NSImage?
    let symbolName: String
    var items: [LauncherResult] = []
    var isLoading: Bool
    /// Whether the typed text has not been used yet, because the person runs live commands with Return.
    var isWaitingForReturn = false
    var errorMessage: String?
    /// Whether the person has used a result, so there is nothing to come back to.
    var isFinished = false
    private(set) var previousPages: [PreviousPage] = []

    init(command: ExtensionManifest.Command, installedExtension: InstalledExtension, icon: NSImage?) {
        let manifest = installedExtension.manifest
        self.installedExtension = installedExtension
        commandID = command.id
        isLive = command.live ?? false
        liveDelay = .seconds(command.liveDelay ?? 0.6)
        isResumable = command.resumable ?? false
        // A live command waits for the person to type.
        isLoading = !isLive
        extensionName = manifest.name
        title = command.title
        placeholder = command.placeholder ?? "Search \(command.title)"
        self.icon = icon
        symbolName = manifest.icon?.symbol ?? ExtensionResults.defaultSymbolName
    }

    /// A live command comes back to the text instead, so it keeps no pages.
    mutating func startAction(from query: String) {
        if !isLive {
            previousPages.append(PreviousPage(items: items, query: query))
        }
        items = []
        errorMessage = nil
        isLoading = true
        isFinished = !isResumable
    }

    /// Using a result ends the command, unless it can be resumed and still runs.
    mutating func useResult() {
        isFinished = !(isResumable && isLoading)
    }

    /// Gets a new identifier, so the outcome of an action that still runs is ignored.
    mutating func returnToPreviousPage() -> PreviousPage? {
        guard let page = previousPages.popLast() else { return nil }
        id = UUID()
        items = page.items
        errorMessage = nil
        isLoading = false
        return page
    }
}
