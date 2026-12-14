extension Thread.Semaphore {
    @usableFromInline
    struct State: Sendable {
        var available: Int
        var outstanding: Int
        var waiters: Int
        var lifecycle: Lifecycle
        var metrics: Metrics

        init(capacity: Int) {
            self.available = capacity
            self.outstanding = 0
            self.waiters = 0
            self.lifecycle = .open
            self.metrics = Metrics()
            self.metrics.available = capacity
        }
    }
}

extension Thread.Semaphore.State {
    mutating func admit() throws(Thread.Semaphore.Error) {
        guard lifecycle == .open else {
            metrics.rejected += 1
            throw .shutdown
        }
    }

    mutating func take() -> Bool {
        guard available > 0 else { return false }
        available -= 1
        outstanding += 1
        metrics.acquisitions += 1
        metrics.outstanding = outstanding
        metrics.available = available
        if outstanding > metrics.peak {
            metrics.peak = outstanding
        }
        return true
    }

    mutating func suspend(_ waiting: inout Bool) {
        waiters += 1
        waiting = true
    }

    mutating func resume(_ waiting: inout Bool) {
        guard waiting else { return }
        waiters -= 1
        precondition(waiters >= 0, "Waiter count underflow")
        waiting = false
    }

    mutating func close() -> Thread.Semaphore.Effect {
        guard lifecycle == .closing, outstanding == 0 else {
            return .none
        }
        lifecycle = .closed
        return .broadcast(.shutdown)
    }
}
