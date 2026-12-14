extension Thread {

    public final class Semaphore: Sendable {
        // swift-linter:disable:next lock without reason
        // REASON: an acquire with no permit left, and shutdown.wait(), park the calling thread until a release or the close, and only a blocking synchronizer's condition can park a thread; a Mutex has no condition to wait on. It holds a condition for each: available and shutdown.
        @usableFromInline
        let state: Synchronizer.Owning<2, State>

        public let capacity: Int

        public init(capacity: Cardinal) {
            precondition(capacity >= .one, "Semaphore capacity must be at least 1")
            let permits = Int(clamping: capacity)
            self.capacity = permits
            self.state = Synchronizer.Owning<2, State>(State(capacity: permits))
        }
    }
}

extension Thread.Semaphore {
    @usableFromInline
    func _acquire() throws(Error) {
        var waiting = false
        try state.wait(condition: Condition.available.ordinal) { (state: inout State) throws(Error) -> Void? in
            state.resume(&waiting)
            try state.admit()
            if state.take() {
                return ()
            }
            state.suspend(&waiting)
            return nil
        }
    }

    @usableFromInline
    func _acquire(timeout duration: Swift.Duration) throws(Error) -> Bool {
        var waiting = false
        let acquired = try state.wait(
            condition: Condition.available.ordinal,
            until: .after(duration, from: Clock.Continuous.now)
        ) { (state: inout State) throws(Error) -> Bool? in
            state.resume(&waiting)
            try state.admit()
            if state.take() {
                return true
            }
            state.suspend(&waiting)
            return nil
        }
        if let acquired {
            return acquired
        }
        state.synchronize { state in
            state.resume(&waiting)
            state.metrics.timeouts += 1
        }
        return false
    }

    @usableFromInline
    func _acquire(cancellation token: Cancellation, poll interval: Swift.Duration) throws(Error) {
        var waiting = false
        while true {
            let acquired: Void? = try state.wait(
                condition: Condition.available.ordinal,
                until: .after(interval, from: Clock.Continuous.now)
            ) { (state: inout State) throws(Error) -> Void? in
                state.resume(&waiting)
                try state.admit()
                if token.isCancelled {
                    state.metrics.cancellations += 1
                    throw .cancelled
                }
                if state.take() {
                    return ()
                }
                state.suspend(&waiting)
                return nil
            }
            if acquired != nil {
                return
            }
        }
    }
}

extension Thread.Semaphore {
    @usableFromInline
    func _release() {
        let effect: Effect = state.synchronize { state in
            state.outstanding -= 1
            state.available += 1
            state.metrics.releases += 1
            state.metrics.outstanding = state.outstanding
            state.metrics.available = state.available

            guard state.lifecycle == .open else {
                return state.close()
            }
            return .signal(.available)
        }
        perform(effect)
    }
}

extension Thread.Semaphore {
    @usableFromInline
    func _shutdown() {
        let effect: Effect = state.synchronize { state in
            guard state.lifecycle == .open else {
                return .none
            }
            state.lifecycle = .closing

            guard state.outstanding == 0 else {
                return .broadcast(.available)
            }
            state.lifecycle = .closed
            return .broadcast(.shutdown)
        }
        perform(effect)
    }

    @usableFromInline
    func _wait() {
        _shutdown()
        state.wait(condition: Condition.shutdown.ordinal) { state in
            state.lifecycle == .closed ? () : nil
        }
    }
}

extension Thread.Semaphore {
    @inline(always)
    func perform(_ effect: Effect) {
        switch effect {
        case .none:
            return

        case .signal(let condition):
            state.signal(condition: condition.ordinal)

        case .broadcast(let condition):
            state.broadcast(condition: condition.ordinal)
        }
    }
}

extension Thread.Semaphore {

    public var metrics: Metrics {
        state.synchronize { state in
            var metrics = state.metrics
            metrics.waiters = state.waiters
            return metrics
        }
    }
}
