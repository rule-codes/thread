import CPU
import Executor
import Kernel_Thread
import Stack_Atomic
import Synchronization

extension Thread.Executor.Loop {

    final class Owner {
        let loop: Thread.Executor.Loop

        private unowned let executor: Thread.Executor
        var ready: Thread.Executor.Ready

        init(loop: Thread.Executor.Loop, executor: Thread.Executor) {
            self.loop = loop
            self.executor = executor
            self.ready = .init(count: loop.timed)
        }
    }
}

extension Thread.Executor.Loop.Owner {

    static let slot: Kernel.Thread.Local<Thread.Executor.Loop.Owner> = Thread.Executor.Current.local()

    func run() {
        Thread.Executor.Current.slot.value = loop
        Self.slot.value = self
        defer {
            Self.slot.value = nil
            Thread.Executor.Current.slot.value = nil
        }
        repeat { runUntilShutdown() } while !loop.inbox.close()
        loop.exited.set()
    }

    private func runUntilShutdown() {
        var idle = Thread.Executor.Idle.State()
        while true {
            if let job = ready.next(loop.inbox.jobs, loop.inbox.timed) {
                executor.run(job)
                idle.ran()
                continue
            }
            guard loop.shutdown.isSet else {
                if idle.hasRun, idle.isOver(at: Clock.Continuous.now, after: loop.idle.period) {
                    loop.idle.reclaim()
                    continue
                }
                loop.inbox.sleep(until: min(ready.schedules.wake, idle.due), unless: { loop.shutdown.isSet })
                continue
            }
            if !ready.schedules.isEmpty {
                ready.flush()
                continue
            }
            Thread.Executor.fence()
            guard loop.isHeld else { return }
            loop.inbox.sleep(unless: { !loop.isHeld })
        }
    }
}
