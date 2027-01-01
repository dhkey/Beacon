import AppKit
import Synchronization
import Testing
@testable import Beacon

@MainActor
struct LiveCommandTests {
    private static let exclaimScript = """
        beacon.registerCommand("run", (query) => [{ title: query + "!", action: { type: "copy", text: query } }]);
        """

    private let sandbox: ExtensionSandbox

    init() throws {
        sandbox = try ExtensionSandbox()
    }

    @Test func liveCommandRunsForTheLatestTextAndCopiesItsResult() async throws {
        let manager = try sandbox.installedManager(
            .live(),
            script: """
                beacon.registerCommand("run", (query) => {
                  if (query === "fail") throw new Error("no luck");
                  return [{ title: query + "!", action: { type: "copy", text: query + "!" } }];
                });
                """)
        let model = makeLauncher(extensions: manager)
        var dismissalCount = 0
        model.onDismiss = { dismissalCount += 1 }

        model.runExtensionCommand(extensionID: "test", commandID: "run")
        #expect(model.commandSession?.isLoading == false)
        #expect(model.results.isEmpty)

        model.query = "a"
        model.query = "ab"
        #expect(model.commandSession?.isLoading == true)
        try await waitUntil { model.commandSession?.isLoading == false }
        #expect(model.results.map(\.title) == ["ab!"])

        model.query = "abc"
        #expect(model.results.map(\.title) == ["ab!"])
        #expect(model.selectedResult == nil)
        model.runSelected()
        #expect(dismissalCount == 0)
        try await waitUntil { model.commandSession?.isLoading == false }
        #expect(model.selectedResult?.title == "abc!")

        model.query = "fail"
        try await waitUntil { model.commandSession?.isLoading == false }
        #expect(model.results.isEmpty)
        #expect(model.commandSession?.errorMessage?.contains("no luck") == true)

        model.query = " "
        #expect(model.commandSession?.isLoading == false)
        #expect(model.commandSession?.errorMessage == nil)
        model.goBack()
        #expect(model.commandSession == nil)
    }

    @Test func liveCommandCanWaitForReturn() async throws {
        let manager = try sandbox.installedManager(.live(), script: Self.exclaimScript)
        let settings = try SettingsModel(
            defaults: isolatedDefaults(named: #function + ".settings"), extensions: manager)
        settings.openSettings(ofExtension: "test")
        #expect(settings.controls == [.liveCommandTrigger])
        #expect(settings.selectedControl == .liveCommandTrigger)
        #expect(settings.liveCommandTrigger == .pause)
        settings.activateSelectedControl()
        #expect(settings.liveCommandTrigger == .returnKey)
        let saved = sandbox.makeSettings()
        #expect(saved.trigger(ofExtension: "test") == .returnKey)

        let model = makeLauncher(extensions: manager)
        var dismissalCount = 0
        model.onDismiss = { dismissalCount += 1 }
        model.runExtensionCommand(extensionID: "test", commandID: "run")
        model.runSelected()
        #expect(model.commandSession?.isLoading == false)

        model.query = "Hi"
        try await Task.sleep(for: .milliseconds(800))
        #expect(model.commandSession?.isWaitingForReturn == true)
        #expect(model.results.isEmpty)
        model.runSelected()
        #expect(model.commandSession?.isLoading == true)
        try await waitUntil { model.selectedResult?.title == "Hi!" }
        #expect(dismissalCount == 0)

        model.query = "Hi there"
        #expect(model.results.isEmpty)
        model.runSelected()
        try await waitUntil { model.selectedResult?.title == "Hi there!" }
        model.runSelected()
        #expect(dismissalCount == 1)
    }

    @Test func launcherComesBackToTheTextUntilAResultIsUsed() async throws {
        let manager = try sandbox.installedManager(.live(), script: Self.exclaimScript)
        let model = makeLauncher(extensions: manager)
        model.runExtensionCommand(extensionID: "test", commandID: "run")
        model.query = "Hi"
        model.prepareForPresentation()
        #expect(model.query == "Hi")
        #expect(model.commandSession?.isLoading == true)
        try await waitUntil { model.selectedResult?.title == "Hi!" }
        model.prepareForPresentation()
        #expect(model.query == "Hi")
        #expect(model.selectedResult?.title == "Hi!")

        model.runSelected()
        model.prepareForPresentation()
        #expect(model.commandSession == nil)
        #expect(model.query.isEmpty)

        model.runExtensionCommand(extensionID: "test", commandID: "run")
        model.query = "Hi"
        manager.uninstall("test")
        model.prepareForPresentation()
        #expect(model.commandSession == nil)
    }

    @Test func pastingCopiesTheTextAndReturnsToTheFieldOnceTheLauncherIsClosed() async throws {
        let pasteboard = Self.uniquePasteboard()
        defer { pasteboard.releaseGlobally() }
        let workspace = WorkspaceSpy()
        let manager = try sandbox.installedManager(
            .live(),
            script: """
                beacon.registerCommand("run", (query) => [{ title: query, action: { type: "paste", text: query } }]);
                """)
        let model = makeLauncher(extensions: manager, pasteboard: pasteboard, workspace: workspace)
        var pasteCountWhenDismissed: Int?
        model.onDismiss = { pasteCountWhenDismissed = workspace.pasteCount }

        model.runExtensionCommand(extensionID: "test", commandID: "run")
        model.query = "Hi!"
        try await waitUntil { model.selectedResult != nil }
        #expect(model.chooseOption(.copy("Hi!")))
        #expect(workspace.pasteCount == 0)

        model.runSelected()
        #expect(pasteboard.string(forType: .string) == "Hi!")
        #expect(pasteCountWhenDismissed == 0)
        #expect(workspace.pasteCount == 1)
    }

    @Test func textIsNotPastedIntoButtonsAndLists() {
        for role in [nil, "AXTextField", "AXTextArea", "AXWebArea"] {
            #expect(FocusedField.mightAcceptText(role: role))
        }
        for role in ["AXButton", "AXOutline", "AXTable"] {
            #expect(!FocusedField.mightAcceptText(role: role))
        }
    }

    @Test(.timeLimit(.minutes(1))) func newTextStopsTheRequestOfTheOldOne() async throws {
        let manifest = ExtensionManifest.live(
            settings: [.server], permissions: ExtensionPermissions(servers: ["api.example.com"], request: true)
        )
        let manager = try sandbox.installedManager(
            manifest,
            script: """
                beacon.registerCommand("run", (query) => {
                  if (query === "slow") beacon.request("server");
                  return [{ title: query, action: { type: "close" } }];
                });
                """)
        let session = try liveSession(of: manager)
        let runner = makeRunner(extensions: manager, server: SilentServer.self)
        var titles: [String] = []
        runner.onFinish = { _, outcome in titles += (try? outcome.get().map(\.title)) ?? ["failed"] }

        runner.runLive(session, query: "slow", after: .zero)
        try await waitUntil { SilentServer.runningCount.withLock { $0 } == 1 }
        runner.runLive(session, query: "fast", after: .zero)
        try await waitUntil { SilentServer.runningCount.withLock { $0 } == 0 }
        try await waitUntil { !titles.isEmpty }
        #expect(titles == ["fast"])
    }

    @Test(.timeLimit(.minutes(1))) func runsStartedWithReturnFinishAfterTheyAreCancelled() async throws {
        let manifest = ExtensionManifest.live(
            settings: [.server], permissions: ExtensionPermissions(servers: ["api.example.com"], request: true)
        )
        let manager = try sandbox.installedManager(
            manifest,
            script: """
                beacon.registerCommand("run", (query) => {
                  beacon.save(beacon.request("server").text);
                  return [{ title: query, action: { type: "close" } }];
                });
                """)
        let runner = makeRunner(extensions: manager, server: WaitingServer.self)
        var finishedCount = 0
        runner.onFinish = { _, _ in finishedCount += 1 }

        runner.runLive(try liveSession(of: manager), query: "Hi")
        try await waitUntil { WaitingServer.isAsked.withLock { $0 } }
        runner.cancelLiveRun()
        WaitingServer.mayAnswer.signal()
        try await waitUntil { manager.storage(ofExtension: "test").load() == #""done""# }
        #expect(finishedCount == 0)
    }

    // MARK: - Helpers

    private func liveSession(of manager: ExtensionManager) throws -> ExtensionCommandSession {
        let installedExtension = try #require(manager.installedExtension(withID: "test"))
        return ExtensionCommandSession(
            command: installedExtension.manifest.commands[0], installedExtension: installedExtension, icon: nil
        )
    }

    private func makeRunner(extensions: ExtensionManager, server: URLProtocol.Type) -> ExtensionCommandRunner {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [server]
        return ExtensionCommandRunner(extensions: extensions, urlSession: URLSession(configuration: configuration))
    }

    private nonisolated static func uniquePasteboard() -> NSPasteboard {
        NSPasteboard(name: NSPasteboard.Name("BeaconTests-\(UUID().uuidString)"))
    }

    private func makeLauncher(
        extensions: ExtensionManager,
        pasteboard: NSPasteboard = uniquePasteboard(),
        workspace: Workspace = WorkspaceSpy(),
        testName: String = #function
    ) -> LauncherModel {
        LauncherModel(
            defaults: isolatedDefaults(named: testName),
            clipboardHistory: ClipboardHistory(
                defaults: isolatedDefaults(named: testName + ".clipboard"),
                pasteboard: pasteboard
            ),
            extensions: extensions,
            workspace: workspace
        )
    }
}

private final class SilentServer: URLProtocol, @unchecked Sendable {
    static let runningCount = Mutex(0)

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() { Self.runningCount.withLock { $0 += 1 } }
    override func stopLoading() { Self.runningCount.withLock { $0 -= 1 } }
}

private final class WaitingServer: URLProtocol, @unchecked Sendable {
    static let isAsked = Mutex(false)
    static let mayAnswer = DispatchSemaphore(value: 0)

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        Self.isAsked.withLock { $0 = true }
        Self.mayAnswer.wait()
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data("done".utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}
