import CPU
import Deque
import Deque_Stealing
import Executor
import Index
import Kernel_Thread
import Ordinal
import Queue
import Stack_Atomic

extension Thread.Executor.Stealing {

    // swift-linter:disable:next unchecked sendable without reason
    // REASON: the deques, the owner's handles, served, schedules and rngState are used only on the worker's own thread; the thieves are lock-free and Sendable; handle is written by start(crew:) and taken once at the end; exited is atomic.
    package final class Worker: @unchecked Sendable {
        let id: Index<Kernel.Thread>
        let deques: InlineArray<5, Queue::Queue<UnownedJob>.DoubleEnded.Stealing>
        let thieves: InlineArray<5, Queue::Queue<UnownedJob>.DoubleEnded.Stealing.Thief>
        let exited: CPU.Atomic.Flag

        private var handle: Kernel.Thread.Handle?
        private var served: InlineArray<5, Int>
        private var rngState: UInt32
        private var schedules: Thread.Executor.Timed.Schedules

        init(id: Index<Kernel.Thread>, count: Thread.Executor.Timed.Count) {
            self.id = id
            let deques = InlineArray<5, Queue::Queue<UnownedJob>.DoubleEnded.Stealing> { _ in
                Queue::Queue<UnownedJob>.DoubleEnded.Stealing(capacity: Index<UnownedJob>.Count(1024))
            }
            self.thieves = InlineArray { band in deques[band].thief }
            self.deques = deques
            self.served = InlineArray(repeating: 0)
            self.exited = .init()
            self.schedules = .init(count: count)

            self.rngState = UInt32(truncatingIfNeeded: id.ordinal.rawValue) &+ 0x9E37_79B9
            if self.rngState == 0 { self.rngState = 1 }
        }
    }
}

extension Thread.Executor.Stealing.Worker {

    private func nextRandom() -> UInt32 {
        rngState ^= rngState &<< 13
        rngState ^= rngState &>> 17
        rngState ^= rngState &<< 5
        return rngState
    }
}

extension Thread.Executor.Stealing.Worker {

    static let fairness = 16

    func push(_ job: UnownedJob) -> UnownedJob? {
        deques[Self.slot(Executor.Job.Band(job.priority))].push(job)
    }

    private static func slot(_ band: Executor.Job.Band) -> Int {
        switch band {
        case .background: 0
        case .utility: 1
        case .default: 2
        case .initiated: 3
        case .interactive: 4
        }
    }

    private var isEmpty: Bool {
        highest(below: deques.count) == nil
    }

    private func highest(below band: Int) -> Int? {
        var candidate = band - 1
        while candidate >= 0 {
            if !deques[candidate].isEmpty { return candidate }
            candidate -= 1
        }
        return nil
    }

    private func take() -> UnownedJob? {
        while var band = highest(below: deques.count) {
            while let lower = highest(below: band) {
                if served[band] < Self.fairness {
                    served[band] += 1
                    break
                }
                served[band] = 0
                band = lower
            }
            if highest(below: band) == nil { served[band] = 0 }
            var higher = band + 1
            while higher < served.count {
                served[higher] = 0
                higher += 1
            }
            if let job = deques[band].take() { return job }
        }
        return nil
    }
}

extension Thread.Executor.Stealing.Worker {
    func start(crew: Thread.Executor.Stealing.Crew) {
        let id = self.id
        self.handle = unsafe Kernel.Thread.trap(
            Ownership.Retained<Thread.Executor.Stealing.Crew>(crew)
        ) { retained in
            let crew = retained.consume()
            crew.workers[id].runLoop(crew: crew)
        }
    }

    func join() throws(Kernel.Thread.Error) {
        try handle.take()?.join()
    }

    func detach() {
        #if os(Windows)
            handle.take()?.detach()
        #else
            do throws(Kernel.Thread.Error) {
                try handle.take()?.detach()
            } catch {
            }
        #endif
    }
}

extension Thread.Executor.Stealing.Worker {

    private func admit(crew: Thread.Executor.Stealing.Crew) -> Bool {
        var jobs = crew.inbox.take()
        if jobs.isEmpty { return false }
        while let link = jobs.next() {
            if push(link.job) != nil, crew.inbox.push(link) == .closed {
                crew.run(link.job)
            }
        }
        return true
    }

    func schedule(_ job: UnownedJob, at instant: Thread.Executor.Timed.Instant, tolerance: Swift.Duration) {
        schedules.schedule(job, at: instant, tolerance: tolerance)
    }

    private func ripen(crew: Thread.Executor.Stealing.Crew) -> Bool {
        schedules.admit(crew.timed)
        var ripe = false
        schedules.fire { job in
            ripe = true
            if push(job) != nil, crew.inbox.push(Executor.Job.Link(job)) == .closed {
                crew.run(job)
            }
        }
        return ripe
    }

    private func steal(crew: Thread.Executor.Stealing.Crew) -> UnownedJob? {
        let count = crew.count
        guard count > .one else { return nil }
        var contended = true
        while contended {
            contended = false
            var victim = Index<Kernel.Thread>(Ordinal(UInt(nextRandom()))) % count
            var visited = Index<Kernel.Thread>.zero
            while visited < count {
                if victim != id, let job = crew.workers[victim].steal(contended: &contended) {
                    return job
                }
                victim = (victim + .one) % count
                visited += .one
            }
        }
        return nil
    }

    private func steal(contended: inout Bool) -> UnownedJob? {
        var band = thieves.count
        while band > 0 {
            band -= 1
            switch thieves[band].steal() {
            case .stolen(let job):
                return job

            case .lost:
                contended = true
                return nil

            case .empty:
                continue
            }
        }
        return nil
    }

    private func next(crew: Thread.Executor.Stealing.Crew) -> UnownedJob? {
        let admitted = admit(crew: crew) || ripen(crew: crew)
        if let job = take() {
            if admitted, !isEmpty { crew.notify() }
            return job
        }
        if let job = steal(crew: crew) {
            crew.notify()
            return job
        }
        return nil
    }

    fileprivate func runLoop(crew: Thread.Executor.Stealing.Crew) {
        crew.local.value = self
        defer {
            crew.local.value = nil
            exited.set()
        }

        while !crew.shutdown.isSet {
            if let job = next(crew: crew) {
                crew.run(job)
                continue
            }
            var found: UnownedJob? = nil
            if !crew.sleep(
                until: schedules.wake,
                unless: {
                    found = next(crew: crew)
                    return found != nil
                }
            ) {
                if let job = found { crew.run(job) }
            }
        }
        drain(crew: crew)
    }

    func drain(crew: Thread.Executor.Stealing.Crew) {
        while true {
            if let job = next(crew: crew) {
                crew.run(job)
                continue
            }
            schedules.admit(crew.timed)
            if !schedules.isEmpty {
                schedules.flush { crew.run($0) }
                continue
            }
            if crew.timed.close() && crew.inbox.close() { return }
        }
    }
}
