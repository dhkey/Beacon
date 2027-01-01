import Foundation

@MainActor
final class LauncherSearch {
    private static let maximumMatchCount = 30

    private let favorites: FavoritesStore
    private let applications: ApplicationIndex
    private let calculations: CalculationSearch
    private let clipboardHistory: ClipboardHistory
    private let vault: Vault
    private let savedCommands: SavedCommandsStore
    private let extensions: ExtensionManager
    private let updater: Updater
    private let extensionResults: ExtensionResults
    private let clipboardResults: ClipboardResults
    private let vaultResults: VaultResults

    /// Kept between keystrokes because looking up extension icons is slow.
    private var extensionCommands: [LauncherResult] = []
    private var extensionListings: [LauncherResult] = []

    init(
        favorites: FavoritesStore,
        applications: ApplicationIndex,
        calculations: CalculationSearch,
        clipboardHistory: ClipboardHistory,
        vault: Vault,
        savedCommands: SavedCommandsStore,
        extensions: ExtensionManager,
        updater: Updater,
        extensionResults: ExtensionResults,
        clipboardResults: ClipboardResults,
        vaultResults: VaultResults
    ) {
        self.favorites = favorites
        self.applications = applications
        self.calculations = calculations
        self.clipboardHistory = clipboardHistory
        self.vault = vault
        self.savedCommands = savedCommands
        self.extensions = extensions
        self.updater = updater
        self.extensionResults = extensionResults
        self.clipboardResults = clipboardResults
        self.vaultResults = vaultResults
    }

    func results(on page: LauncherPage, for query: String) -> [LauncherResult] {
        switch page {
        case .home:
            SearchMatcher.normalized(query).isEmpty ? favoriteResults() : matchingResults(for: query)
        case .extensionCommand(let session):
            session.isLive ? session.items : SearchMatcher.filtered(session.items, by: query)
        case .extensions:
            SearchMatcher.filtered(extensionListings, by: query)
        case .clipboardHistory:
            clipboardHistory.entries(matching: query).map(clipboardResults.result)
        case .vault:
            vault.items(matching: query).map(vaultResults.result)
        case .vaultItemName(let item):
            VaultResults.renaming(item, to: query)
        case .terminal:
            [.terminal]
        case .newSavedCommand:
            SavedCommandResults.saving(query)
        }
    }

    func reloadExtensions() {
        extensionCommands = extensions.installed.flatMap(extensionResults.commands)
        extensionListings = extensions.listings.map(extensionResults.listing)
    }

    private func favoriteResults() -> [LauncherResult] {
        let resultsByID = Dictionary(uniqueKeysWithValues: searchableResults().map { ($0.id, $0) })
        let availableUpdate = updater.release == nil ? [] : [LauncherResult.update(from: updater)]
        return favorites.ids.compactMap { resultsByID[$0] } + availableUpdate
    }

    private func matchingResults(for query: String) -> [LauncherResult] {
        let matches = SearchMatcher.bestMatches(in: searchableResults(), for: query)
        return [calculations.result(for: query)].compactMap(\.self)
            + matches.prefix(Self.maximumMatchCount)
            + [LauncherResult.webSearch(for: query)].compactMap(\.self)
    }

    private func searchableResults() -> [LauncherResult] {
        LauncherResult.builtInCommands
            + [.update(from: updater)]
            + savedCommands.commands.map(LauncherResult.savedCommand)
            + extensionCommands
            + applications.applications.map(LauncherResult.application)
    }
}
