import CPU
import Deque_Stealing
import Executor
import Index
import Ordinal
import Stack_Atomic
import Tagged

extension Thread.Executor {

    // swift-linter:disable:next unchecked sendable without reason
    // REASON: every stored property is let; crew is not Sendable itself, but its inbox and its workers' thieves' handles are lock-free, each owner's handle is used only on its worker's thread, and its flags are atomic.
    public final class Stealing: TaskExecutor, @unchecked Sendable {
        public let hops = Executor::Executor.Hop.Count()

        let crew: Crew
        public let count: Kernel.Thread.Count

        public init(_ options: Options = .init()) {
            self.count = options.count
            let crew = Crew(
                workers: Array(count: options.count) { position in Worker(id: position) },
                count: options.count,
                followsOverride: options.override == .tracked
            )
            self.crew = crew
            crew.pool = self
            for worker in crew.workers {
                worker.start(crew: crew)
            }
        }

        deinit {
            crew.end()
            for worker in crew.workers {
                worker.detach()
            }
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
        switch crew.inbox.push(Executor.Job.Link(job)) {
        case .added, .wake:
            crew.notify()

        case .closed:
            guard crew.local.value != nil else {
                preconditionFailure(
                    "Thread.Executor.Stealing.enqueue(_:) after shutdown() closed its inbox: the job cannot run on the executor's threads"
                )
            }
            run(job)
        }
    }

    public func asUnownedTaskExecutor() -> UnownedTaskExecutor {
        unsafe UnownedTaskExecutor(ordinary: self)
    }

    func run(_ job: UnownedJob) {
        unsafe Thread.Executor.runJob(
            job,
            onTask: asUnownedTaskExecutor(),
            followsOverride: crew.followsOverride
        )
    }
}

extension Thread.Executor.Stealing {

    public func isIsolatingCurrentContext() -> Bool? {
        crew.local.value != nil
    }

    // swift-linter:disable:next compound identifier
    // REASON: the same check as SerialExecutor.checkIsolated(), the standard library's name, which the serial executors implement; the pool keeps the name so that it reads as they do.
    public func checkIsolated() {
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
        return (0..<total).map { Executor.Affinity(index: Ordinal(UInt($0)), count: Cardinal(UInt(total))) }
    }
}
