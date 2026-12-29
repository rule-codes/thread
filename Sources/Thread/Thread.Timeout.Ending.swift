import Synchronization

extension Thread.Timeout {
    final class Ending<Answer>: Sendable {
        // SAFETY: the waiter and the answer meet once; the lock is held only to hand the one continuation or the one answer over, never across a suspension.
        let state = Mutex<State>(State())
    }
}

extension Thread.Timeout.Ending {
    func begin(_ continuation: CheckedContinuation<Answer?, Never>) {
        let early = state.withLock { state -> Parcel? in
            guard let ended = state.ended else {
                state.waiting = continuation
                return nil
            }
            state.ended = nil
            return ended
        }
        if let early { continuation.resume(returning: early.answer) }
    }

    func end(with answer: sending Answer?, before handover: (@Sendable () -> Void)? = nil) -> Bool {
        let parcel = Parcel(answer: answer)
        let first = state.withLock { state -> Bool in
            guard !state.done else { return false }
            state.done = true
            return true
        }
        guard first else { return false }
        handover?()
        let waiting = state.withLock { state -> CheckedContinuation<Answer?, Never>? in
            guard let waiting = state.waiting else {
                state.ended = parcel
                return nil
            }
            state.waiting = nil
            return waiting
        }
        waiting?.resume(returning: parcel.answer)
        return true
    }
}
