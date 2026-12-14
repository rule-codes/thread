import Synchronization

extension Thread.Timeout {
    final class Ending<Answer>: Sendable {
        // swift-linter:disable:next lock without reason
        // REASON: the waiter and the answer meet once; the lock is held only to hand the one continuation or the one answer over, never across a suspension.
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

    func end(with answer: sending Answer?) -> Bool {
        let parcel = Parcel(answer: answer)
        let (first, waiting) = state.withLock { state -> (Bool, CheckedContinuation<Answer?, Never>?) in
            guard !state.done else { return (false, nil) }
            state.done = true
            guard let waiting = state.waiting else {
                state.ended = parcel
                return (true, nil)
            }
            state.waiting = nil
            return (true, waiting)
        }
        waiting?.resume(returning: parcel.answer)
        return first
    }
}
