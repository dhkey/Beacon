import Foundation

@MainActor
final class ExtensionCommandRunner {
    typealias Outcome = Result<[ExtensionItem], Error>

    var onFinish: ((ExtensionCommandSession, Outcome) -> Void)?

    private let extensions: ExtensionManager
    private var liveRun: Task<Void, Never>?
    private var runningActions: Set<Action> = []
    /// The action whose outcome the person waits for, and the session that shows it.
    private var awaitedAction: (action: Action, session: ExtensionCommandSession)?

    private struct Action: Hashable {
        let extensionID: String
        let id: String
        let argument: String?
    }

    init(extensions: ExtensionManager) {
        self.extensions = extensions
    }

    func run(_ session: ExtensionCommandSession) {
        Task {
            let outcome = await outcome(of: .command(session.commandID, query: nil), in: session)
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
            let outcome = await outcome(of: .action(id, argument: argument), in: session)
            runningActions.remove(action)
            guard let awaitedAction, awaitedAction.action == action else { return }
            self.awaitedAction = nil
            onFinish?(awaitedAction.session, outcome)
        }
    }

    func runLive(_ session: ExtensionCommandSession, query: String, after delay: Duration? = nil) {
        cancelLiveRun()
        liveRun = Task {
            if let delay {
                try? await Task.sleep(for: delay)
                guard !Task.isCancelled else { return }
            }
            let outcome = await outcome(of: .command(session.commandID, query: query), in: session)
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

    private func outcome(of call: ExtensionRuntime.Call, in session: ExtensionCommandSession) async -> Outcome {
        let installedExtension = session.installedExtension
        let values = extensions.settings.values(for: installedExtension)
        let textIDs = installedExtension.settings.filter { $0.type == .text }.map(\.id)
        return await ExtensionRuntime.run(
            call,
            in: installedExtension,
            services: ExtensionRuntime.Services(
                sender: .sending(with: installedExtension.settings, values: values),
                storage: extensions.storage(ofExtension: installedExtension.id),
                textSettings: values.filter { textIDs.contains($0.key) }
            )
        )
    }
}
