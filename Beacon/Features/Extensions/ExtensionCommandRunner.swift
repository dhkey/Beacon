import Foundation

@MainActor
final class ExtensionCommandRunner {
    typealias Outcome = Result<[ExtensionItem], Error>

    var onFinish: ((ExtensionCommandSession, Outcome) -> Void)?

    private let extensions: ExtensionManager
    private var liveRun: Task<Void, Never>?

    init(extensions: ExtensionManager) {
        self.extensions = extensions
    }

    func run(_ session: ExtensionCommandSession) {
        Task { await execute(.command(session.commandID, query: nil), in: session) }
    }

    func runAction(_ id: String, argument: String?, in session: ExtensionCommandSession) {
        let run = Task { await execute(.action(id, argument: argument), in: session) }
        if session.isLive {
            cancelLiveRun()
            liveRun = run
        }
    }

    func runLive(_ session: ExtensionCommandSession, query: String, after delay: Duration? = nil) {
        cancelLiveRun()
        liveRun = Task {
            if let delay {
                try? await Task.sleep(for: delay)
                guard !Task.isCancelled else { return }
            }
            await execute(.command(session.commandID, query: query), in: session)
        }
    }

    func cancelLiveRun() {
        liveRun?.cancel()
    }

    private func execute(_ call: ExtensionRuntime.Call, in session: ExtensionCommandSession) async {
        let installedExtension = session.installedExtension
        let values = extensions.settings.values(for: installedExtension)
        let textIDs = installedExtension.settings.filter { $0.type == .text }.map(\.id)
        let outcome = await ExtensionRuntime.run(
            call,
            in: installedExtension,
            services: ExtensionRuntime.Services(
                sender: .sending(with: installedExtension.settings, values: values),
                storage: extensions.storage(ofExtension: installedExtension.id),
                textSettings: values.filter { textIDs.contains($0.key) }
            )
        )
        guard !Task.isCancelled else { return }
        onFinish?(session, outcome)
    }
}
