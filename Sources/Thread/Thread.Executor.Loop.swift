import CPU
import Executor
import Kernel_Thread
import Stack_Atomic
import Synchronization

extension Thread.Executor {

    final class Loop: Sendable {

        let mode: Mode
        let followsOverride: Bool
        let idle: Thread.Executor.Idle

        let inbox: Thread.Executor.Wait.Inbox
        let shutdown: CPU.Atomic.Flag
        let exited: CPU.Atomic.Flag
        let holds: Atomic<Int>

        let timed: Thread.Executor.Timed.Count

        init(mode: Mode, followsOverride: Bool, idle: Thread.Executor.Idle = .init()) {
            self.mode = mode
            self.followsOverride = followsOverride
            self.idle = idle
            self.inbox = .init()
            self.shutdown = .init()
            self.exited = .init()
            self.holds = .init(0)
            self.timed = .init()
        }
    }
}

extension Thread.Executor.Loop {

    var isHeld: Bool { holds.load(ordering: .sequentiallyConsistent) != 0 }

    func schedule(_ job: UnownedJob, at instant: Thread.Executor.Timed.Instant, tolerance: Swift.Duration) -> Bool {
        if let owner = Owner.slot.value, owner.loop === self {
            owner.ready.schedules.schedule(job, at: instant, tolerance: tolerance)
            return true
        }
        return inbox.push(Thread.Executor.Timed.Node(job: job, instant: instant, tolerance: tolerance))
    }

    func end() {
        shutdown.set()
        Thread.Executor.fence()
        inbox.wake()
    }
}
