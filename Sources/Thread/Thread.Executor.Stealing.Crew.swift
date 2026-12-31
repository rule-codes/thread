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
        private let due: Atomic<UInt64>
        private let kept: Atomic<Bool>
        // SAFETY: a worker with no job must block, and a timed job runs on whichever worker is free; the lock guards the counts of workers asleep and of permits, the keeper's instant and the timed jobs, on the way to sleep, on a wake and when timed jobs come or fall due. An enqueue takes it only when sleepers says a worker sleeps, and a worker between jobs only when a timed job came or is due, or when a sleeper has to keep the time.
        private let idle: Synchronizer.Owning<2, Idle>

        init(workers: [Worker], timed: Thread.Executor.Timed.Count, followsOverride: Bool) {
            self.workers = workers
            self.inbox = Executor.Job.Inbox()
            self.timed = .init()
            self.tally = timed
            self.shutdown = .init()
            self.followsOverride = followsOverride
            self.sleepers = .init(Atomic<Int>(0))
            self.due = .init(.max)
            self.kept = .init(false)
            self.idle = .init(Idle(schedules: .init(count: timed)))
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
        idle.synchronize { _ in shutdown.set() }
        idle.broadcast(condition: 0)
        idle.broadcast(condition: 1)
    }

    func close() -> Bool {
        timed.close() && inbox.close()
    }

    func join() {
        for worker in workers { worker.handle.join() }
    }
}

extension Thread.Executor.Stealing.Crew {

    var isTiming: Bool { due.load(ordering: .acquiring) != .max }

    func schedule(_ job: UnownedJob, at instant: Thread.Executor.Timed.Instant, tolerance: Swift.Duration) {
        signal(
            idle.synchronize { idle in
                idle.schedules.schedule(job, at: instant, tolerance: tolerance)
                return retime(&idle)
            }
        )
    }

    func ripen(_ body: (UnownedJob) -> Void) -> Bool {
        var arrived = timed.take()
        if arrived.isEmpty {
            let next = due.load(ordering: .acquiring)
            if next == .max || Clock.Continuous.now.offset.ticks < next { return false }
        }
        var ripe = false
        signal(
            idle.synchronize { idle in
                while let link = arrived.next() {
                    let node = link.take()
                    idle.schedules.schedule(node.job, at: node.instant, tolerance: node.tolerance)
                }
                idle.schedules.fire { job in
                    ripe = true
                    body(job)
                }
                return retime(&idle)
            }
        )
        return ripe
    }

    func flush(_ body: (UnownedJob) -> Void) {
        signal(
            idle.synchronize { idle in
                idle.schedules.flush(body)
                return retime(&idle)
            }
        )
    }

    private func retime(_ idle: inout Idle) -> Idle.Call? {
        guard !idle.schedules.isEmpty else {
            due.store(.max, ordering: .releasing)
            return nil
        }
        guard let earliest = idle.schedules.earliest else {
            due.store(.max - 1, ordering: .releasing)
            return nil
        }
        due.store(earliest.offset.ticks, ordering: .releasing)
        guard let keeper = idle.keeper else { return idle.permit() }
        return earliest < keeper ? idle.rouse() : nil
    }
}

extension Thread.Executor.Stealing.Crew {

    func notify() {
        Thread.Executor.fence()
        guard sleepers.value.load(ordering: .sequentiallyConsistent) > 0 else { return }
        signal(idle.synchronize { $0.permit() ?? $0.rouse() })
    }

    func relay() {
        guard isTiming, !kept.load(ordering: .acquiring), sleepers.value.load(ordering: .sequentiallyConsistent) > 0 else { return }
        signal(idle.synchronize { idle in idle.keeper == nil ? idle.permit() : nil })
    }

    private func signal(_ call: Idle.Call?) {
        switch call {
        case .sleeper: idle.signal(condition: 0)
        case .keeper: idle.signal(condition: 1)
        case nil: break
        }
    }

    func sleep(unless found: () -> Bool) -> Bool {
        idle.synchronize { $0.asleep += 1 }
        sleepers.value.wrappingAdd(1, ordering: .sequentiallyConsistent)
        Thread.Executor.fence()
        defer { sleepers.value.wrappingSubtract(1, ordering: .sequentiallyConsistent) }
        if shutdown.isSet || found() {
            idle.synchronize { $0.leave() }
            return false
        }
        let deadline = idle.synchronize { idle -> Clock.Continuous.Instant? in
            guard idle.permits == 0, !shutdown.isSet, idle.keeper == nil, let earliest = idle.schedules.earliest else { return nil }
            idle.asleep -= 1
            idle.keeper = earliest
            kept.store(true, ordering: .releasing)
            return earliest
        }
        if let deadline {
            keep(until: deadline)
        } else {
            idle.wait(condition: 0) { idle -> Void? in
                guard idle.permits > 0 || shutdown.isSet else { return nil }
                if idle.permits > 0 { idle.permits -= 1 }
                idle.asleep -= 1
                return ()
            }
        }
        return true
    }

    private func keep(until deadline: Clock.Continuous.Instant) {
        _ = idle.wait(condition: 1, until: .at(deadline)) { idle, expired -> Void? in
            guard idle.roused || shutdown.isSet || expired else { return nil }
            idle.roused = false
            idle.keeper = nil
            kept.store(false, ordering: .releasing)
            return ()
        }
    }
}

extension Swift.Duration {

    fileprivate var ticks: UInt64 {
        min(UInt64(clamping: attoseconds / 1_000_000_000), .max - 2)
    }
}
