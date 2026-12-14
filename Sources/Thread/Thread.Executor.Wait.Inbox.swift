import Executor
import Stack_Atomic

extension Thread.Executor.Wait {

    struct Inbox: ~Copyable, Sendable {
        let jobs: Executor.Job.Inbox
        let timed: Thread.Executor.Timed.Inbox
        // swift-linter:disable:next lock without reason
        // REASON: a loop with no job must block; the lock guards only the way to sleep and a wake, and an enqueue takes it only when its push found the loop parked.
        let wait: Condvar

        init() {
            self.jobs = Executor.Job.Inbox()
            self.timed = Thread.Executor.Timed.Inbox()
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

    func push(_ node: Thread.Executor.Timed.Node) -> Bool {
        let link = Thread.Executor.Timed.Link(node)
        switch timed.push(link) {
        case .added:
            return true

        case .wake:
            wake()
            return true

        case .closed:
            return push(link.take().job)
        }
    }

    func wake() {
        wait.withLock {}
        wait.wake.all()
    }

    func sleep(until deadline: Clock.Continuous.Deadline = .never, unless halted: () -> Bool) {
        guard jobs.park(), timed.park() else { return }
        wait.withLock {
            while !halted() && jobs.park() && timed.park() {
                guard wait.wait(until: deadline) else { return }
            }
        }
    }

    func close() -> Bool {
        timed.close() && jobs.close()
    }
}
