import Synchronization

extension Thread.Timeout.Timer {
    final class Relay: TaskExecutor, Sendable {
        let executor: Thread.Executor
        let delay: Swift.Duration
        let started: Atomic<Bool>

        init(executor: Thread.Executor, delay: Swift.Duration) {
            self.executor = executor
            self.delay = delay
            self.started = .init(false)
        }
    }
}

extension Thread.Timeout.Timer.Relay {
    func enqueue(_ job: consuming ExecutorJob) {
        guard started.exchange(true, ordering: .acquiringAndReleasing) else {
            executor.enqueue(job, after: delay, clock: ContinuousClock())
            return
        }
        executor.enqueue(job)
    }
}
