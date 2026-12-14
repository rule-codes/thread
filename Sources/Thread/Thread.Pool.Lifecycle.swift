internal import Synchronizer

extension Thread.Pool {

    @usableFromInline final class Lifecycle: Sendable {
        // swift-linter:disable:next lock without reason
        // REASON: wait() parks the thread that shuts the pool down until the count of running operations is zero, and only a blocking synchronizer's condition can park a thread; a Mutex has no condition to wait on.
        private let state = Synchronizer.Owning<1, State>(State())
        private let maximum: Int

        init(maximum: Int) {
            self.maximum = maximum
        }
    }
}

extension Thread.Pool.Lifecycle {

    func reserve() throws(Thread.Pool.Error) {
        let maximum = self.maximum
        try state.synchronize { (state: inout State) throws(Thread.Pool.Error) in
            guard state.open else { throw .shutdown }
            guard state.count < maximum else { throw .capacity }
            state.count += 1
        }
    }

    func register(
        _ id: ObjectIdentifier,
        continuation: CheckedContinuation<Thread.Pool.Error?, Never>
    ) -> Bool {
        state.synchronize { state in
            guard state.open else { return false }
            precondition(state.deliveries[id] == nil, "Thread-pool delivery identity reused")
            state.deliveries[id] = continuation
            return true
        }
    }

    func admit(_ id: ObjectIdentifier) -> Bool {
        state.synchronize { state in state.open && state.deliveries[id] != nil }
    }

    func resolve(
        _ id: ObjectIdentifier
    ) -> CheckedContinuation<Thread.Pool.Error?, Never>? {
        state.synchronize { state in state.deliveries.removeValue(forKey: id) }
    }

    func release() {
        let idle = state.synchronize { state in
            state.count -= 1
            precondition(state.count >= 0, "Thread-pool releases outnumber reservations")
            return state.count == 0
        }
        if idle {
            state.broadcast()
        }
    }

    func close() -> [CheckedContinuation<Thread.Pool.Error?, Never>] {
        state.synchronize { state in
            state.open = false
            let continuations = Array(state.deliveries.values)
            state.deliveries.removeAll(keepingCapacity: true)
            return continuations
        }
    }

    func wait() {
        state.wait { state in state.count == 0 ? () : nil }
    }
}
