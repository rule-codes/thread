import CPU
import Executor
import Kernel_Thread
import Stack_Atomic
import Synchronization
import Synchronizer

extension Thread.Executor.Stealing {

    final class Crew: Sendable {
        let workers: [Worker]
        let inbox: Executor.Job.Inbox
        let timed: Thread.Executor.Timed.Inbox
        let tally: Thread.Executor.Timed.Count
        let shutdown: CPU.Atomic.Flag
        let followsOverride: Bool

        private let sleepers: CPU.Cache.Padded<Atomic<Int>>
        // SAFETY: a worker with no job must block; the lock guards only the counts of workers asleep and of permits, on the way to sleep and on a wake, and an enqueue takes it only when sleepers says a worker sleeps.
        private let idle: Synchronizer.Owning<1, Idle>

        init(workers: [Worker], timed: Thread.Executor.Timed.Count, followsOverride: Bool) {
            self.workers = workers
            self.inbox = Executor.Job.Inbox()
            self.timed = .init()
            self.tally = timed
            self.shutdown = .init()
            self.followsOverride = followsOverride
            self.sleepers = .init(Atomic<Int>(0))
            self.idle = .init(Idle())
        }
    }
}

extension Thread.Executor.Stealing.Crew {

    var current: Thread.Executor.Stealing.Worker.Owner? {
        guard let owner = Thread.Executor.Stealing.Worker.Owner.slot.value, owner.crew === self else { return nil }
        return owner
    }
}

extension Thread.Executor.Stealing.Crew {
    func end() {
        shutdown.set()
        idle.synchronize { _ in }
        idle.broadcast(condition: 0)
    }

    func close() -> Bool {
        timed.close() && inbox.close()
    }

    func join() {
        let own = current?.worker
        for worker in workers where worker !== own { worker.join() }
        own?.detach()
    }
}

extension Thread.Executor.Stealing.Crew {

    private static func fence() {
        atomicMemoryFence(ordering: .sequentiallyConsistent)
    }

    func notify() {
        Self.fence()
        guard sleepers.value.load(ordering: .sequentiallyConsistent) > 0 else { return }
        let signal: Bool = idle.synchronize { idle in
            guard idle.permits < idle.asleep else { return false }
            idle.permits += 1
            return true
        }
        if signal { idle.signal(condition: 0) }
    }

    func sleep(until wake: @autoclosure () -> Clock.Continuous.Deadline, unless found: () -> Bool) -> Bool {
        idle.synchronize { $0.asleep += 1 }
        sleepers.value.wrappingAdd(1, ordering: .sequentiallyConsistent)
        Self.fence()
        defer { sleepers.value.wrappingSubtract(1, ordering: .sequentiallyConsistent) }
        if shutdown.isSet || found() {
            idle.synchronize { idle in
                idle.asleep -= 1
                idle.permits = min(idle.permits, idle.asleep)
            }
            return false
        }
        _ = idle.wait(condition: 0, until: wake()) { idle, expired -> Void? in
            guard idle.permits > 0 || shutdown.isSet || expired else { return nil }
            if idle.permits > 0 { idle.permits -= 1 }
            idle.asleep -= 1
            return ()
        }
        return true
    }
}
