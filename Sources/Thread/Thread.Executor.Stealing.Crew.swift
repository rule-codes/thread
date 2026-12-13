import CPU
extension Thread.Executor.Stealing {

    final class Crew {
        let workers: [Worker]
        let shutdown: CPU.Atomic.Flag
        let count: Kernel.Thread.Count
        let priorityTracking: Bool

        unowned var pool: Thread.Executor.Stealing?

        init(workers: [Worker], count: Kernel.Thread.Count, priorityTracking: Bool) {
            self.workers = workers
            self.shutdown = .init()
            self.count = count
            self.priorityTracking = priorityTracking
            self.pool = nil
        }
    }
}

extension Thread.Executor.Stealing.Crew {
    func end() {
        shutdown.set()
        for worker in workers { worker.wake() }
    }

    func run(_ job: UnownedJob) {
        pool?.run(job)
    }
}
