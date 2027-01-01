import Foundation
import Testing
@testable import Beacon

@MainActor
struct ExtensionCommandTests {
    private let sandbox: ExtensionSandbox

    init() throws {
        sandbox = try ExtensionSandbox()
    }

    @Test func extensionCommandShowsSearchableItemsAndReturnsToResults() async throws {
        let manager = try sandbox.installedManager()
        let model = LauncherModel(defaults: isolatedDefaults(named: #function), extensions: manager)
        var dismissalCount = 0
        model.onDismiss = { dismissalCount += 1 }

        model.query = "open recent"
        // Running anything other than the extension command would open the web search in a browser.
        try #require(model.results.first?.id == "extension:test:open-recent")
        #expect(model.results.first?.subtitle == "Test Extension")
        #expect(model.results.first?.isExtensionCommand == true)

        model.runSelected()
        #expect(model.commandSession?.title == "Open Recent")
        #expect(model.commandSession?.placeholder == "Search recent items")
        #expect(model.query.isEmpty)
        try await waitUntilLoaded(model)

        #expect(model.results.map(\.title) == ["Alpha", "Beta"])
        #expect(!model.results.contains { $0.isExtensionCommand })
        #expect(!model.chooseOption(.toggleFavorite))
        #expect(!model.canReorderFavoriteForSelection)

        model.query = "beta"
        #expect(model.results.map(\.title) == ["Beta"])

        model.goBack()
        #expect(model.commandSession == nil)
        #expect(model.query.isEmpty)
        #expect(dismissalCount == 0)

        model.goBack()
        #expect(dismissalCount == 1)
    }

    @Test func itemsListTheOptionsOfTheirExtensionFirst() async throws {
        let manager = try sandbox.installedManager(
            script: """
                beacon.registerCommand("open-recent", () => [
                  {
                    title: "Alpha",
                    action: { type: "open", target: "/tmp/alpha", application: "com.example.editor" },
                    options: [
                      { title: "Open on Example", icon: { symbol: "globe" }, action: { type: "open", target: "https://example.com/alpha" } },
                    ],
                  },
                  { title: "Beta", action: { type: "open", target: "https://example.com/beta" } },
                ]);
                """)
        let workspace = WorkspaceSpy()
        let model = LauncherModel(
            defaults: isolatedDefaults(named: #function),
            extensions: manager,
            workspace: workspace
        )
        model.runExtensionCommand(extensionID: "test", commandID: "open-recent")
        try await waitUntilLoaded(model)

        model.toggleOptions()
        #expect(model.optionsMenu?.options.map(\.title) == ["Open on Example", "Show in Finder", "Copy Path"])
        #expect(model.optionsMenu?.options.first?.symbolName == "globe")
        model.runSelected()
        #expect(workspace.openedURLs == [URL(string: "https://example.com/alpha")!])

        model.moveSelection(by: 1)
        model.toggleOptions()
        #expect(model.optionsMenu?.options.map(\.title) == ["Copy Link"])
    }

    @Test func actionsShowTheirItemsAndEscapeReturnsToTheList() async throws {
        let manager = try sandbox.installedManager(
            script: """
                beacon.registerCommand("open-recent", () => ["Alpha", "Beta"].map((title) => (
                  { title, action: { type: "run", action: "start", argument: title } }
                )));
                beacon.registerAction("start", (title) => {
                  if (title === "Beta") throw new Error("no luck");
                  return [{ title: `Started ${title}`, action: { type: "close" } }];
                });
                """)
        let model = LauncherModel(defaults: isolatedDefaults(named: #function), extensions: manager)
        var dismissalCount = 0
        model.onDismiss = { dismissalCount += 1 }
        model.runExtensionCommand(extensionID: "test", commandID: "open-recent")
        try await waitUntilLoaded(model)

        model.query = "beta"
        model.runSelected()
        #expect(model.commandSession?.isLoading == true)
        #expect(model.selectedResult == nil)
        #expect(model.query.isEmpty)
        try await waitUntilLoaded(model)
        #expect(model.commandSession?.errorMessage?.contains("no luck") == true)

        model.goBack()
        #expect(model.query == "beta")
        #expect(model.results.map(\.title) == ["Beta"])
        #expect(model.commandSession?.errorMessage == nil)

        model.query = "alpha"
        model.runSelected()
        try await waitUntilLoaded(model)
        #expect(model.results.map(\.title) == ["Started Alpha"])
        #expect(dismissalCount == 0)
        model.runSelected()
        #expect(dismissalCount == 1)
    }

    @Test func leavingARunningActionIgnoresItsOutcome() async throws {
        let manager = try sandbox.installedManager(
            script: """
                beacon.registerCommand("open-recent", () => [
                  { title: "Alpha", action: { type: "run", action: "start" } },
                ]);
                beacon.registerAction("start", () => [{ title: "Started", action: { type: "close" } }]);
                """)
        let model = LauncherModel(defaults: isolatedDefaults(named: #function), extensions: manager)
        model.runExtensionCommand(extensionID: "test", commandID: "open-recent")
        try await waitUntilLoaded(model)

        model.runSelected()
        model.goBack()
        #expect(model.results.map(\.title) == ["Alpha"])
        try await Task.sleep(for: .milliseconds(300))
        #expect(model.results.map(\.title) == ["Alpha"])
        model.goBack()
        #expect(model.commandSession == nil)
    }

    @Test func choosingAnItemAgainDoesNotRepeatItsRunningAction() async throws {
        let end = sandbox.root.appending(path: "end")
        let manager = try sandbox.installedManager(
            script: """
                beacon.registerCommand("open-recent", () => [
                  { title: "Alpha", action: { type: "run", action: "start", argument: "Alpha" } },
                ]);
                beacon.registerAction("start", () => {
                  const runs = (beacon.load() ?? 0) + 1;
                  beacon.save(runs);
                  while (!beacon.fileExists("\(end.path)"));
                  return [{ title: `Run ${runs}`, action: { type: "close" } }];
                });
                """)
        let model = LauncherModel(defaults: isolatedDefaults(named: #function), extensions: manager)
        model.runExtensionCommand(extensionID: "test", commandID: "open-recent")
        try await waitUntilLoaded(model)

        model.runSelected()
        let storage = manager.storage(ofExtension: "test")
        try await waitUntil { storage.load() == "1" }
        model.goBack()
        model.runSelected()
        #expect(model.commandSession?.isLoading == true)
        model.query = "typed"
        model.query = ""
        try Data().write(to: end)
        try await waitUntilLoaded(model)
        #expect(model.results.map(\.title) == ["Run 1"])
        #expect(storage.load() == "1")

        model.goBack()
        model.goBack()
        model.runExtensionCommand(extensionID: "test", commandID: "open-recent")
        try await waitUntilLoaded(model)
        model.runSelected()
        try await waitUntilLoaded(model)
        #expect(model.results.map(\.title) == ["Run 2"])
    }

    @Test func runningActionsShowTheirProgress() async throws {
        let step = sandbox.root.appending(path: "step")
        let end = sandbox.root.appending(path: "end")
        let manager = try sandbox.installedManager(
            script: """
                const item = (title) => ({ title, action: { type: "close" } });
                beacon.registerCommand("open-recent", () => [
                  { title: "Alpha", action: { type: "run", action: "start" } },
                ]);
                beacon.registerAction("start", () => {
                  beacon.show([item("Half"), item("Other")]);
                  while (!beacon.fileExists("\(step.path)"));
                  beacon.show([item("Almost"), item("Other")]);
                  while (!beacon.fileExists("\(end.path)"));
                  return [item("Done"), item("Other")];
                });
                """)
        let model = LauncherModel(defaults: isolatedDefaults(named: #function), extensions: manager)
        model.runExtensionCommand(extensionID: "test", commandID: "open-recent")
        try await waitUntilLoaded(model)

        model.runSelected()
        try await waitUntil { model.results.map(\.title) == ["Half", "Other"] }
        #expect(model.commandSession?.isLoading == true)

        model.goBack()
        try Data().write(to: step)
        try await Task.sleep(for: .milliseconds(100))
        #expect(model.results.map(\.title) == ["Alpha"])

        model.runSelected()
        try Data().write(to: end)
        try await waitUntilLoaded(model)
        #expect(model.results.map(\.title) == ["Done", "Other"])
    }

    @Test(arguments: [true, false])
    func resumableCommandsStayWhileTheLauncherIsClosed(isResumable: Bool) async throws {
        let end = sandbox.root.appending(path: "end")
        let manager = try sandbox.installedManager(
            .recentItems(commands: [.init(id: "open-recent", title: "Open Recent", resumable: isResumable)]),
            script: """
                beacon.registerCommand("open-recent", () => [
                  { title: "Alpha", action: { type: "run", action: "start" } },
                ]);
                beacon.registerAction("start", () => {
                  beacon.show([{ title: "Half", action: { type: "close" } }]);
                  while (!beacon.fileExists("\(end.path)"));
                  return [{ title: "Done", action: { type: "close" } }];
                });
                """
        )
        let model = LauncherModel(defaults: isolatedDefaults(named: #function), extensions: manager)
        model.runExtensionCommand(extensionID: "test", commandID: "open-recent")
        try await waitUntilLoaded(model)
        model.runSelected()
        try await waitUntil { model.results.map(\.title) == ["Half"] }

        model.runSelected()
        model.prepareForPresentation()
        try Data().write(to: end)
        guard isResumable else {
            #expect(model.commandSession == nil)
            return
        }
        #expect(model.commandSession?.isLoading == true)
        try await waitUntilLoaded(model)
        model.prepareForPresentation()
        #expect(model.results.map(\.title) == ["Done"])

        model.runSelected()
        model.prepareForPresentation()
        #expect(model.commandSession == nil)
    }

    @Test func showingItemsKeepsTheSelection() async throws {
        let manager = try sandbox.installedManager()
        let model = LauncherModel(defaults: isolatedDefaults(named: #function), extensions: manager)
        model.runExtensionCommand(extensionID: "test", commandID: "open-recent")
        try await waitUntilLoaded(model)
        model.moveSelection(by: 1)

        let session = try #require(model.commandSession)
        model.show(["Alpha 2", "Beta 2"].map { ExtensionItem(title: $0, action: .close) }, in: session)
        #expect(model.results.map(\.title) == ["Alpha 2", "Beta 2"])
        #expect(model.selectedResult?.title == "Beta 2")
    }

    @Test func launcherIsReleasedWhileACommandRuns() async throws {
        let manager = try sandbox.installedManager(
            script: """
                beacon.registerCommand("open-recent", () => {
                  beacon.show([{ title: "Alpha", action: { type: "close" } }]);
                  return [{ title: "Beta", action: { type: "close" } }];
                });
                """)
        weak var releasedModel: LauncherModel?
        do {
            let model = LauncherModel(defaults: isolatedDefaults(named: #function), extensions: manager)
            releasedModel = model
            model.runExtensionCommand(extensionID: "test", commandID: "open-recent")
        }
        try await waitUntil { releasedModel == nil }
    }

    @Test func failingExtensionCommandShowsItsError() async throws {
        let manager = try sandbox.installedManager(
            script: """
                beacon.registerCommand("open-recent", () => { throw new Error("no recent items"); });
                """)
        let model = LauncherModel(defaults: isolatedDefaults(named: #function), extensions: manager)

        model.runExtensionCommand(extensionID: "test", commandID: "open-recent")
        try await waitUntilLoaded(model)

        #expect(model.results.isEmpty)
        #expect(model.commandSession?.errorMessage?.contains("no recent items") == true)

        model.prepareForPresentation()
        #expect(model.commandSession == nil)
    }

    @Test func uninstallingAnExtensionRemovesItsCommands() throws {
        let manager = try sandbox.installedManager()
        let model = LauncherModel(defaults: isolatedDefaults(named: #function), extensions: manager)

        model.query = "open recent"
        #expect(model.results.contains { $0.id == "extension:test:open-recent" })

        manager.uninstall("test")
        #expect(!model.results.contains { $0.id == "extension:test:open-recent" })
    }

    // MARK: - Helpers

    private func waitUntilLoaded(_ model: LauncherModel) async throws {
        try await waitUntil { model.commandSession?.isLoading == false }
    }
}
