import Executor
import Stack_Atomic
import Synchronizer

extension Thread.Executor.Wait {

    struct Inbox: ~Copyable, Sendable {
        let jobs: Executor.Job.Inbox
        let timed: Thread.Executor.Timed.Inbox
        // SAFETY: a loop with no job must block; the lock guards only the way to sleep and a wake, and an enqueue takes it only when its push found the loop parked.
        let wait: Synchronizer.Blocking<1>

        #if os(Windows)
            let message: Thread.Executor.Wait.Message?
        #endif

        init() {
            #if os(Windows)
                self.message = nil
            #endif
            self.jobs = Executor.Job.Inbox()
            self.timed = Thread.Executor.Timed.Inbox()
            self.wait = .init()
        }

        #if os(Windows)
            init(message: Thread.Executor.Wait.Message) {
                self.message = message
                self.jobs = Executor.Job.Inbox()
                self.timed = Thread.Executor.Timed.Inbox()
                self.wait = .init()
            }
        #endif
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
        #if os(Windows)
            if let message {
                message.signal()
                return
            }
        #endif
        wait.synchronize {}
        wait.broadcast(condition: 0)
    }

    func sleep(until deadline: Clock.Continuous.Deadline = .never, unless halted: () -> Bool) {
        guard jobs.park(), timed.park() else { return }
        #if os(Windows)
            if let message {
                if !halted() && jobs.park() && timed.park() {
                    message.wait(until: deadline)
                }
                return
            }
        #endif
        wait.synchronize {
            while !halted() && jobs.park() && timed.park() {
                guard wait.wait(condition: 0, until: deadline) else { return }
            }
        }
    }

    func close() -> Bool {
        timed.close() && jobs.close()
    }
}
