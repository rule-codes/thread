import Synchronization

extension Thread.Executor.Timed {

    final class Node: Sendable {
        let job: UnownedJob
        let instant: Instant
        let tolerance: Swift.Duration
        let link: Atomic<UInt>

        init(job: UnownedJob, instant: Instant, tolerance: Swift.Duration) {
            self.job = job
            self.instant = instant
            self.tolerance = tolerance
            self.link = Atomic(0)
        }
    }
}
