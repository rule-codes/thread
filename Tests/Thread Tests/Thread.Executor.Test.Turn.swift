import Synchronization

@testable import Thread

extension Thread.Executor.Test {

    final class Turn: Sendable {
        static let exit = Turn()

        // SAFETY: a Mutex, not an actor: these fields change together in one step with no await inside; no atomic holds them.
        private let state = Mutex<State>(State())
    }
}

extension Thread.Executor.Test.Turn {

    fileprivate struct State {
        var held = false
        var waiting: [CheckedContinuation<Void, Never>] = []
    }

    func take() async {
        await withCheckedContinuation { continuation in
            let free = state.withLock { state in
                guard state.held else {
                    state.held = true
                    return true
                }
                state.waiting.append(continuation)
                return false
            }
            if free { continuation.resume() }
        }
    }

    func give() {
        let next: CheckedContinuation<Void, Never>? = state.withLock { state in
            guard !state.waiting.isEmpty else {
                state.held = false
                return nil
            }
            return state.waiting.removeFirst()
        }
        next?.resume()
    }
}
