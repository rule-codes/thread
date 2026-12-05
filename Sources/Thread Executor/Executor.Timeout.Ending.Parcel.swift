#if canImport(Dispatch)
    extension Executor.Timeout.Ending {
        // swift-linter:disable:next unchecked sendable without reason
        // REASON: an answer is handed over once: `end(with:)` takes it as `sending`, at most one end is kept, and that one is given to exactly one waiter, so no two contexts ever hold it.
        /// An end on its way to the waiter.
        struct Parcel: @unchecked Sendable {
            let answer: Answer?
        }
    }
#endif
