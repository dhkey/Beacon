import Synchronization

/// Tells a script that its run was cancelled. The script blocks a thread outside of any task, so it cannot notice.
nonisolated final class ExtensionCancellation: Sendable {
    private struct State {
        var isCancelled = false
        var requests: Task<Void, Never>?
    }

    private let state = Mutex(State())

    func cancel() {
        let requests = state.withLock { state in
            state.isCancelled = true
            return state.requests
        }
        requests?.cancel()
    }

    func check() throws {
        if state.withLock({ $0.isCancelled }) { throw CancellationError() }
    }

    func stopWhenCancelled(_ requests: Task<Void, Never>) {
        let isCancelled = state.withLock { state in
            state.requests = requests
            return state.isCancelled
        }
        if isCancelled { requests.cancel() }
    }
}
