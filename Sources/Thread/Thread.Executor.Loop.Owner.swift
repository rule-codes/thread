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
        while true {
            if let job = ready.next(loop.inbox.jobs, loop.inbox.timed) {
                executor.run(job)
                continue
            }
            guard loop.shutdown.isSet else {
                loop.inbox.sleep(until: ready.schedules.wake, unless: { loop.shutdown.isSet })
                continue
            }
            if !ready.schedules.isEmpty {
                ready.flush()
                continue
            }
            Thread.Executor.fence()
            guard loop.holds.load(ordering: .sequentiallyConsistent) == 0 else {
                loop.inbox.sleep(unless: { loop.holds.load(ordering: .sequentiallyConsistent) == 0 })
                continue
            }
            return
        }
    }
}
