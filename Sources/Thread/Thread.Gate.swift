extension Thread {

    public final class Gate: Sendable {
        // SAFETY: wait() parks the calling thread until open() is called, and only a blocking synchronizer's condition can park a thread; a Mutex has no condition to wait on, and an actor cannot be awaited from a thread that must block.
        private let state = Synchronizer.Owning<1, Bool>(false)

        public init() {}
    }
}

extension Thread.Gate {

    public func open() {
        let didOpen = state.synchronize { isOpen in
            guard !isOpen else { return false }
            isOpen = true
            return true
        }
        if didOpen {
            state.broadcast(condition: 0)
        }
    }

    public func wait() {
        state.wait(condition: 0) { isOpen in isOpen ? () : nil }
    }

    public func wait(timeout: Swift.Duration) -> Bool {
        state.wait(condition: 0, until: .after(timeout, from: Clock.Continuous.now)) { isOpen, _ in isOpen ? true : nil } ?? false
    }

    public var isOpen: Bool {
        state.synchronize { $0 }
    }
}
