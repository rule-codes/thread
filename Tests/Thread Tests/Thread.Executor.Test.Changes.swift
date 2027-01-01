import Synchronization

@testable import Thread

extension Thread.Executor.Test {

    final class Changes: Sendable {
        // SAFETY: a Mutex, not an actor: a waiter is added in one step with the check of its condition; no atomic holds a collection.
        private let waiting = Mutex<[CheckedContinuation<Void, Never>]>([])

        func changed() {
            let woken = waiting.withLock { waiting in
                defer { waiting = [] }
                return waiting
            }
            for continuation in woken { continuation.resume() }
        }

        func until(_ condition: () -> Bool) async {
            while !condition() && !Task.isCancelled {
                await withTaskCancellationHandler {
                    await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                        let isOver = waiting.withLock { waiting in
                            guard !condition() && !Task.isCancelled else { return true }
                            waiting.append(continuation)
                            return false
                        }
                        if isOver { continuation.resume() }
                    }
                } onCancel: {
                    changed()
                }
            }
        }
    }
}
