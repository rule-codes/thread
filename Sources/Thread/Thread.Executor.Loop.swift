import CPU
import Executor
import Kernel_Thread
import Stack_Atomic
import Synchronization

extension Thread.Executor {

    final class Loop {

        let mode: Mode
        let followsOverride: Bool

        let inbox: Thread.Executor.Wait.Inbox
        let shutdown: CPU.Atomic.Flag
        let exited: CPU.Atomic.Flag
        let holds: Atomic<Int>

        var queue: Executor.Job.Priority
        var schedules: Thread.Executor.Timed.Schedules
        let timed: Thread.Executor.Timed.Count

        unowned var executor: Thread.Executor?

        init(mode: Mode, followsOverride: Bool) {
            self.mode = mode
            self.followsOverride = followsOverride
            self.inbox = .init()
            self.shutdown = .init()
            self.exited = .init()
            self.holds = .init(0)
            self.queue = .init()
            let timed = Thread.Executor.Timed.Count()
            self.timed = timed
            self.schedules = .init(count: timed)
            self.executor = nil
        }
    }
}

extension Thread.Executor.Loop {

    func run() {
        Thread.Executor.Current.slot.value = self
        defer { Thread.Executor.Current.slot.value = nil }
        while true {
            admit()
            if let job = queue.pop() {
                guard let executor else { return }
                executor.run(job)
                continue
            }
            guard shutdown.isSet else {
                inbox.sleep(until: schedules.wake, unless: { shutdown.isSet })
                continue
            }
            if !schedules.isEmpty {
                schedules.flush { queue.push($0) }
                continue
            }
            atomicMemoryFence(ordering: .sequentiallyConsistent)
            guard holds.load(ordering: .sequentiallyConsistent) == 0 else {
                inbox.sleep(unless: { holds.load(ordering: .sequentiallyConsistent) == 0 })
                continue
            }
            guard inbox.close() else { continue }
            exited.set()
            return
        }
    }

    private func admit() {
        var jobs = inbox.jobs.take()
        while let link = jobs.next() {
            queue.push(link.job)
        }
        schedules.admit(inbox.timed)
        schedules.fire { queue.push($0) }
    }

    func schedule(_ job: UnownedJob, at instant: Thread.Executor.Timed.Instant, tolerance: Swift.Duration) -> Bool {
        if Thread.Executor.Current.slot.value === self {
            schedules.schedule(job, at: instant, tolerance: tolerance)
            return true
        }
        return inbox.push(Thread.Executor.Timed.Node(job: job, instant: instant, tolerance: tolerance))
    }

    func end() {
        shutdown.set()
        atomicMemoryFence(ordering: .sequentiallyConsistent)
        inbox.wake()
    }
}
