#if canImport(Dispatch)
    import Synchronization

    extension Thread.Timeout {
        final class Ending<Answer>: Sendable {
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
#endif
