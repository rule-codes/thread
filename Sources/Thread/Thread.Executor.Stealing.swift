import Index
import Ordinal
import Synchronization
import Tagged

extension Thread.Executor {

    // swift-linter:disable:next unchecked sendable without reason
    // REASON: every stored property is let; crew is not Sendable itself, but its workers guard their queues with their own locks and its shutdown flag is atomic.
    public final class Stealing: TaskExecutor, @unchecked Sendable {
        public let hops = Executor::Executor.Hop.Count()

        let crew: Crew
        private let cursor: Atomic<Index<Kernel.Thread>>
        public let count: Kernel.Thread.Count

        public init(_ options: Options = .init()) {
            self.count = options.count
            self.cursor = .init(.zero)
            let crew = Crew(
                workers: Array(count: options.count) { position in Worker(id: position) },
                count: options.count,
                priorityTracking: options.priority == .tracked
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
        if crew.workers[cursor.advance(within: count)].enqueue(job) { return }
        run(job)
    }

    public func asUnownedTaskExecutor() -> UnownedTaskExecutor {
        unsafe UnownedTaskExecutor(ordinary: self)
    }

    func run(_ job: UnownedJob) {
        unsafe Thread.Executor.runJob(
            job,
            onTask: asUnownedTaskExecutor(),
            priorityTracking: crew.priorityTracking
        )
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
        if crew.workers.allSatisfy({ $0.runtime == .terminated }) { return .terminated }
        return crew.shutdown.isSet ? .draining : .running
    }

    public var affinities: [Executor.Affinity] {
        let total = crew.workers.count
        return (0..<total).map { Executor.Affinity(index: Ordinal(UInt($0)), count: Cardinal(UInt(total))) }
    }
}
