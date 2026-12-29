import CPU
import Deque
import Deque_Stealing
import Executor
import Index
import Kernel_Thread
import Ordinal
import Queue
import Stack_Atomic
import Synchronization

extension Thread.Executor.Stealing.Worker {

    // SAFETY: executor is an unowned reference to the pool, which stays alive until each worker has ended: its deinit joins them, or drains on the last one.
    @safe
    final class Owner {
        let worker: Thread.Executor.Stealing.Worker
        let crew: Thread.Executor.Stealing.Crew

        private let executor: UnownedTaskExecutor
        private let deques: Deques
        private var served: Thread.Executor.Stealing.Bands<Int>
        private var rngState: UInt32
        private var schedules: Thread.Executor.Timed.Schedules

        init(
            worker: Thread.Executor.Stealing.Worker,
            crew: Thread.Executor.Stealing.Crew,
            executor: UnownedTaskExecutor,
            deques: consuming Deques
        ) {
            self.worker = worker
            self.crew = crew
            unsafe self.executor = executor
            self.deques = deques
            self.served = Thread.Executor.Stealing.Bands { _ in 0 }
            self.schedules = .init(count: crew.tally)

            self.rngState = (UInt32(truncatingIfNeeded: worker.id.ordinal.rawValue) &+ 0x9E37_79B9) &* 2 | 1
        }
    }
}

extension Thread.Executor.Stealing.Worker.Owner {

    private func nextRandom() -> UInt32 {
        rngState ^= rngState &<< 13
        rngState ^= rngState &>> 17
        rngState ^= rngState &<< 5
        return rngState
    }
}

extension Thread.Executor.Stealing.Worker.Owner {

    static let slot: Kernel.Thread.Local<Thread.Executor.Stealing.Worker.Owner> = Thread.Executor.Current.local()

    static let fairness = 16

    func push(_ job: UnownedJob) -> UnownedJob? {
        deques.read(Executor.Job.Band(job.priority)) { $0.push(job) }
    }

    private var isEmpty: Bool {
        highest(from: .interactive) == nil
    }

    private func highest(from band: Executor.Job.Band?) -> Executor.Job.Band? {
        var candidate = band
        while let band = candidate {
            if deques.read(band, { !$0.isEmpty }) { return band }
            candidate = band.lower
        }
        return nil
    }

    private func take() -> UnownedJob? {
        while var band = highest(from: .interactive) {
            while let lower = highest(from: band.lower) {
                let waits = served.write(band) { served in
                    served = served < Self.fairness ? served &+ 1 : 0
                    return served > 0
                }
                if waits { break }
                band = lower
            }
            if highest(from: band.lower) == nil { served.write(band) { $0 = 0 } }
            var higher = band.higher
            while let band = higher {
                served.write(band) { $0 = 0 }
                higher = band.higher
            }
            if let job = deques.read(band, { $0.take() }) { return job }
        }
        return nil
    }
}

extension Thread.Executor.Stealing.Worker.Owner {

    func run(_ job: UnownedJob) {
        unsafe Thread.Executor.runJob(job, onTask: executor, followsOverride: crew.followsOverride)
    }

    private func keep(_ job: UnownedJob) {
        if push(job) != nil, crew.inbox.push(Executor.Job.Link(job)) == .closed {
            run(job)
        }
    }

    private func admit() -> Bool {
        var jobs = crew.inbox.take()
        if jobs.isEmpty { return false }
        while let link = jobs.next() {
            keep(link.job)
        }
        return true
    }

    func schedule(_ job: UnownedJob, at instant: Thread.Executor.Timed.Instant, tolerance: Swift.Duration) {
        schedules.schedule(job, at: instant, tolerance: tolerance)
    }

    private func ripen() -> Bool {
        schedules.admit(crew.timed)
        var ripe = false
        var refused: [UnownedJob] = []
        schedules.fire { job in
            ripe = true
            if push(job) != nil { refused.append(job) }
        }
        for job in refused { keep(job) }
        return ripe
    }

    private func steal() -> UnownedJob? {
        let workers = crew.workers
        guard workers.count > 1 else { return nil }
        var contended = true
        while contended {
            contended = false
            let first = Int(nextRandom() & 0x7FFF_FFFF) % workers.count
            for victim in workers.dropFirst(first) where victim !== worker {
                if let job = victim.steal(contended: &contended) { return job }
            }
            for victim in workers.prefix(first) where victim !== worker {
                if let job = victim.steal(contended: &contended) { return job }
            }
        }
        return nil
    }

    private func next() -> UnownedJob? {
        let admitted = admit() || ripen()
        if let job = take() {
            if admitted, !isEmpty { crew.notify() }
            return job
        }
        if let job = steal() {
            crew.notify()
            return job
        }
        return nil
    }

    func run() {
        Self.slot.value = self
        defer {
            Self.slot.value = nil
            worker.exited.store(true, ordering: .releasing)
        }

        while !crew.shutdown.isSet {
            if let job = next() {
                run(job)
                continue
            }
            var found: UnownedJob? = nil
            if !crew.sleep(
                until: schedules.wake,
                unless: {
                    found = next()
                    return found != nil
                }
            ) {
                if let job = found { run(job) }
            }
        }
        drain()
    }

    func drain() {
        repeat {
            while let job = next() { run(job) }
            schedules.admit(crew.timed)
            var due: [UnownedJob] = []
            schedules.flush { due.append($0) }
            for job in due { run(job) }
        } while !isEmpty || !schedules.isEmpty || !crew.close()
    }
}
