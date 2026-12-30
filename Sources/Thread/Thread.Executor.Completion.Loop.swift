import CPU
import Executor
import Kernel_Completion
import Kernel_Event
import Kernel_Thread
import Stack_Atomic
package import Synchronization

extension Thread.Executor.Completion {

    package final class Loop: Sendable {

        let inbox: Executor.Job.Inbox
        let timed: Thread.Executor.Timed.Inbox
        // SAFETY: a lock, not an actor: the loop waits in the kernel on its own thread and cannot await; that thread's jobs submit between two waits, so the lock is never waited for.
        package let source: Mutex<Source>
        let wakeup: Kernel.Wakeup.Channel
        let shutdown: CPU.Atomic.Flag
        let exited: CPU.Atomic.Flag
        let count: Thread.Executor.Timed.Count

        init(kernel: consuming sending Kernel.Completion) {
            self.inbox = Executor.Job.Inbox()
            self.timed = .init()
            self.wakeup = kernel.wakeup
            self.source = Mutex(Source(kernel: consume kernel))
            self.shutdown = .init()
            self.exited = .init()
            self.count = .init()
        }
    }
}

extension Thread.Executor.Completion.Loop {

    func push(_ job: UnownedJob) -> Bool {
        switch inbox.push(Executor.Job.Link(job)) {
        case .added:
            return true

        case .wake:
            wake()
            return true

        case .closed:
            return false
        }
    }

    func schedule(_ job: UnownedJob, at instant: Thread.Executor.Timed.Instant, tolerance: Swift.Duration) -> Bool {
        if let owner = Owner.slot.value, owner.loop === self {
            owner.ready.schedules.schedule(job, at: instant, tolerance: tolerance)
            return true
        }
        let link = Thread.Executor.Timed.Link(
            Thread.Executor.Timed.Node(job: job, instant: instant, tolerance: tolerance)
        )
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
        wakeup.wake()
    }

    func end() {
        shutdown.set()
        wake()
    }
}
