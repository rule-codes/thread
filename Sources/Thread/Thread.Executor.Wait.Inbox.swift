import Executor
import Stack_Atomic

extension Thread.Executor.Wait {

    struct Inbox: ~Copyable, Sendable {
        let jobs: Executor.Job.Inbox
        // swift-linter:disable:next lock without reason
        // REASON: a loop with no job must block; the lock guards only the way to sleep and a wake, and an enqueue takes it only when its push found the loop parked.
        let wait: Condvar

        init() {
            self.jobs = Executor.Job.Inbox()
            self.wait = .init()
        }
    }
}

extension Thread.Executor.Wait.Inbox {

    func push(_ job: UnownedJob) -> Bool {
        switch jobs.push(Executor.Job.Link(job)) {
        case .added:
            return true

        case .wake:
            wake()
            return true

        case .closed:
            return false
        }
    }

    func wake() {
        wait.withLock {}
        wait.wake.all()
    }

    func sleep(unless halted: () -> Bool) {
        guard jobs.park() else { return }
        wait.withLock {
            while !halted() && jobs.park() {
                wait.wait()
            }
        }
    }
}
