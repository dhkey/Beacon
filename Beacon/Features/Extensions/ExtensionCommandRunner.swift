import Foundation

@MainActor
final class ExtensionCommandRunner {
    typealias Outcome = Result<[ExtensionItem], Error>

    var onShow: ((ExtensionCommandSession, [ExtensionItem]) -> Void)?
    var onFinish: ((ExtensionCommandSession, Outcome) -> Void)?

    private let extensions: ExtensionManager
    private let urlSession: URLSession
    private var liveRun: Task<Void, Never>?
    private var runningActions: Set<Action> = []
    /// The action whose outcome the person waits for, and the session that shows it.
    private var awaitedAction: (action: Action, session: ExtensionCommandSession)?

    private struct Action: Hashable {
        let extensionID: String
        let id: String
        let argument: String?
    }

    init(extensions: ExtensionManager, urlSession: URLSession = ExtensionSender.privateSession) {
        self.extensions = extensions
        self.urlSession = urlSession
    }

    func run(_ session: ExtensionCommandSession) {
        Task {
            let outcome = await outcome(of: .command(session.commandID, query: nil), in: session) { items in
                onShow?(session, items)
            }
            onFinish?(session, outcome)
        }
    }

    /// Does not start an action again while it runs, because the person can leave it and choose the same item once
    /// more. The session then gets the outcome of the first run.
    func runAction(_ id: String, argument: String?, in session: ExtensionCommandSession) {
        cancelLiveRun()
        let action = Action(extensionID: session.installedExtension.id, id: id, argument: argument)
        awaitedAction = (action, session)
        guard runningActions.insert(action).inserted else { return }

        Task {
            let outcome = await outcome(of: .action(id, argument: argument), in: session) { items in
                guard let awaitedAction, awaitedAction.action == action else { return }
                onShow?(awaitedAction.session, items)
            }
            runningActions.remove(action)
            guard let awaitedAction, awaitedAction.action == action else { return }
            self.awaitedAction = nil
            onFinish?(awaitedAction.session, outcome)
        }
    }

    /// Without a delay, the person started the run with Return, so it still finishes what it sends and saves when it
    /// is cancelled.
    func runLive(_ session: ExtensionCommandSession, query: String, after delay: Duration? = nil) {
        cancelLiveRun()
        liveRun = Task {
            if let delay {
                try? await Task.sleep(for: delay)
                guard !Task.isCancelled else { return }
            }
            let call = ExtensionRuntime.Call.command(session.commandID, query: query)
            let outcome = await outcome(of: call, in: session, stopsWhenCancelled: delay != nil) { items in
                onShow?(session, items)
            }
            guard !Task.isCancelled else { return }
            onFinish?(session, outcome)
        }
    }

    func cancelLiveRun() {
        liveRun?.cancel()
        if awaitedAction?.session.isLive == true {
            awaitedAction = nil
        }
    }

    /// Skips items that a script replaces before Beacon could show them, so it cannot flood the main actor.
    private func outcome(
        of call: ExtensionRuntime.Call,
        in session: ExtensionCommandSession,
        stopsWhenCancelled: Bool = false,
        onShow: ([ExtensionItem]) -> Void
    ) async -> Outcome {
        let installedExtension = session.installedExtension
        let values = extensions.settings.values(for: installedExtension)
        let textIDs = installedExtension.settings.filter { $0.type == .text }.map(\.id)
        let (shownItems, continuation) = AsyncStream.makeStream(
            of: [ExtensionItem].self, bufferingPolicy: .bufferingNewest(1)
        )
        let services = ExtensionRuntime.Services(
            sender: .sending(with: installedExtension.settings, values: values, session: urlSession),
            storage: extensions.storage(ofExtension: installedExtension.id),
            textSettings: values.filter { textIDs.contains($0.key) },
            show: { continuation.yield($0) }
        )
        let run = Task {
            defer { continuation.finish() }
            return await ExtensionRuntime.run(call, in: installedExtension, services: services)
        }
        return await withTaskCancellationHandler {
            for await items in shownItems {
                onShow(items)
            }
            return await run.value
        } onCancel: {
            if stopsWhenCancelled { run.cancel() }
        }
    }
}
