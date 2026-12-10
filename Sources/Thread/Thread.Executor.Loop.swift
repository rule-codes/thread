import Index
import Queue
extension Thread.Executor {

    final class Loop {

        let mode: Mode
        let priorityTracking: Bool

        let wait: Thread.Executor.Wait.Condvar
        var jobs: Queue::Queue<UnownedJob>
        let shutdown: Executor::Executor.Shutdown.Flag

        var exited: Bool

        unowned var executor: Thread.Executor?

        init(mode: Mode, priorityTracking: Bool) {
            self.mode = mode
            self.priorityTracking = priorityTracking
            self.wait = .init()
            self.jobs = .init(minimumCapacity: Index<UnownedJob>.Count(64))
            self.shutdown = .init()
            self.exited = false
            self.executor = nil
        }
    }
}

extension Thread.Executor.Loop {

    func run() {
        while true {
            let job: UnownedJob? = wait.withLock {
                while jobs.isEmpty && !shutdown.isSet {
                    wait.wait()
                }
                guard !shutdown.isSet || !jobs.isEmpty else {
                    exited = true
                    return nil
                }
                return jobs.dequeue()
            }
            guard let job, let executor else { return }
            executor.run(job)
        }
    }

    func end() {
        wait.withLock {
            shutdown.set()
        }
        wait.wake.all()
    }
}
