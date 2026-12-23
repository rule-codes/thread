import Synchronization

extension Thread.Watch {
    final class Loop<Watched: TaskExecutor>: Sendable {
        let executor: Watched
        let interval: Swift.Duration
        let limit: Swift.Duration
        let stalled: @Sendable (Swift.Duration) -> Void
        let answered = Atomic<UInt64>(0)
        let latch = Latch()

        init(
            executor: Watched,
            interval: Swift.Duration,
            limit: Swift.Duration,
            stalled: @escaping @Sendable (Swift.Duration) -> Void
        ) {
            self.executor = executor
            self.interval = interval
            self.limit = limit
            self.stalled = stalled
        }
    }
}

extension Thread.Watch.Loop {
    func run() {
        let step = Swift.max(limit / 10, .milliseconds(1))
        var sent: UInt64 = 0
        while true {
            sent &+= 1
            let number = sent
            let start = ContinuousClock.now
            let submitted = latch.unlessEnded {
                Task(executorPreference: executor) { [self] in
                    answered.store(number, ordering: .releasing)
                }
            }
            guard let probe = submitted else { return }
            while answered.load(ordering: .acquiring) != number {
                let waited = ContinuousClock.now - start
                if waited >= limit {
                    probe.cancel()
                    if !latch.ended.isOpen { stalled(waited) }
                    return
                }
                if latch.ended.wait(timeout: Swift.min(step, limit - waited)) {
                    probe.cancel()
                    return
                }
            }
            if latch.ended.wait(timeout: interval) { return }
        }
    }
}
