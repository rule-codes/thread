extension Thread.Executor.Timed {

    final class Node {
        let job: UnownedJob
        let instant: Instant
        let tolerance: Swift.Duration
        var link: UInt

        init(job: UnownedJob, instant: Instant, tolerance: Swift.Duration) {
            self.job = job
            self.instant = instant
            self.tolerance = tolerance
            self.link = 0
        }
    }
}
