import CPU
import Deque_Stealing
import Executor
import Index
public import Kernel_Thread
import Ordinal
import Stack_Atomic
import Tagged

extension Thread.Executor {

    // SAFETY: every stored property is let; crew is not Sendable itself, but its inbox and its workers' thieves' handles are lock-free, each owner's handle is used only on its worker's thread, and its flags are atomic.
    public final class Stealing: TaskExecutor, @unchecked Sendable {
        public let hops = Executor::Executor.Hop.Count()

        let crew: Crew
        public let count: Kernel.Thread.Count

        public init(_ options: Options = .init()) {
            self.count = options.count
            let timed = Thread.Executor.Timed.Count()
            let workers = (0..<UInt(options.count.underlying)).map { position in
                Worker(id: Index<Kernel.Thread>(Ordinal(position)), count: timed)
            }
            let crew = Crew(
                workers: workers,
                count: options.count,
                timed: timed,
                followsOverride: options.override == .tracked
            )
            self.crew = crew
            unsafe crew.executor = UnownedTaskExecutor(ordinary: self)
            let thread = options.thread.named("stealing")
            for worker in crew.workers {
                worker.start(crew: crew, thread: thread.numbered(worker.id))
            }
        }

        deinit {
            crew.end()
            let current = crew.local.value
            current?.drain(crew: crew)
            for worker in crew.workers where worker !== current {

                do throws(Kernel.Thread.Error) {
                    try worker.join()
                } catch {
                }
            }
            current?.detach()
        }
    }
}

extension Thread.Executor.Stealing {
    public func enqueue(_ job: consuming ExecutorJob) {
        enqueue(UnownedJob(job))
    }

    public func enqueue(_ job: UnownedJob) {
        hops.record()
        if let worker = crew.local.value, worker.push(job) == nil {
            crew.notify()
            return
        }
        let published = Thread.Executor.holding(crew) {
            guard crew.inbox.push(Executor.Job.Link(job)) != .closed else { return false }
            crew.notify()
            return true
        }
        if !published {
            guard crew.local.value != nil else {
                preconditionFailure(
                    "Thread.Executor.Stealing.enqueue(_:) after shutdown() closed its inbox: the job cannot run on the executor's threads"
                )
            }
            crew.run(job)
        }
    }

    public var timed: Thread.Executor.Timed.Count { crew.tally }

    public func enqueue<Kept: _Concurrency.Clock>(
        _ job: consuming ExecutorJob,
        after delay: Kept.Duration,
        tolerance: Kept.Duration? = nil,
        clock: Kept
    ) {
        schedule(UnownedJob(job), at: .init(after: delay, clock: clock), tolerance: Thread.Executor.Timed.Instant.tolerance(tolerance))
    }

    public func enqueue<Kept: _Concurrency.Clock>(
        _ job: consuming ExecutorJob,
        at instant: Kept.Instant,
        tolerance: Kept.Duration? = nil,
        clock: Kept
    ) {
        schedule(UnownedJob(job), at: .init(at: instant, clock: clock), tolerance: Thread.Executor.Timed.Instant.tolerance(tolerance))
    }

    func schedule(_ job: UnownedJob, at instant: Thread.Executor.Timed.Instant, tolerance: Swift.Duration) {
        if let worker = crew.local.value {
            hops.record()
            worker.schedule(job, at: instant, tolerance: tolerance)
            return
        }
        let link = Thread.Executor.Timed.Link(
            Thread.Executor.Timed.Node(job: job, instant: instant, tolerance: tolerance)
        )
        let published = Thread.Executor.holding(self) {
            guard crew.timed.push(link) != .closed else { return false }
            hops.record()
            crew.notify()
            return true
        }
        if !published {
            enqueue(link.take().job)
        }
    }

    public func asUnownedTaskExecutor() -> UnownedTaskExecutor {
        unsafe UnownedTaskExecutor(ordinary: self)
    }
}

extension Thread.Executor.Stealing {

    public func isIsolatingCurrentContext() -> Bool? {
        crew.local.value != nil
    }

    public func check() {
        guard isIsolatingCurrentContext() == true else {
            preconditionFailure(
                "Thread.Executor.Stealing: current thread is not a worker thread of the pool"
            )
        }
    }
}

extension Thread.Executor.Stealing {

    public func shutdown() {
        crew.end()
        for worker in crew.workers {

            do throws(Kernel.Thread.Error) {
                try worker.join()
            } catch {
            }
        }
    }
}

extension Thread.Executor.Stealing {

    public var runtime: Executor.Runtime {
        if crew.workers.allSatisfy({ $0.exited.isSet }) { return .terminated }
        return crew.shutdown.isSet ? .draining : .running
    }

    public var affinities: [Executor.Affinity] {
        let total = crew.workers.count
        return (0..<total).compactMap { Executor.Affinity(index: Ordinal(UInt($0)), count: Cardinal(UInt(total))) }
    }
}
