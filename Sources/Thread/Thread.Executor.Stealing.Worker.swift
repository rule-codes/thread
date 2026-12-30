import CPU
import Deque
import Deque_Stealing
import Executor
import Index
import Kernel_Thread
import Ordinal
import Queue
import Synchronization

extension Thread.Executor.Stealing {

    final class Worker: Sendable {
        let id: Index<Kernel.Thread>
        let thieves: Bands<Queue::Queue<UnownedJob>.DoubleEnded.Stealing.Thief>
        let exited: Atomic<Bool>

        // SAFETY: a lock, because the worker's thread takes its deques once, when it starts, and has no actor to await them from.
        private let deques: Mutex<Deques?>
        let handle: Thread.Executor.Handle

        init(id: Index<Kernel.Thread>) {
            self.id = id
            let deques = Self.empty()
            self.thieves = Bands { band in deques.read(band) { $0.thief } }
            self.deques = Mutex(deques)
            self.handle = Thread.Executor.Handle()
            self.exited = Atomic(false)
        }
    }
}

extension Thread.Executor.Stealing.Worker {

    typealias Deques = Thread.Executor.Stealing.Bands<Queue::Queue<UnownedJob>.DoubleEnded.Stealing>

    static func empty() -> Deques {
        Deques { _ in Queue::Queue<UnownedJob>.DoubleEnded.Stealing(capacity: Index<UnownedJob>.Count(1024)) }
    }

    func start(
        crew: Thread.Executor.Stealing.Crew,
        executor: UnownedTaskExecutor,
        thread: Kernel.Thread.Spawn.Options
    ) {
        handle.keep(
            Kernel.Thread.trap(thread, crew) { crew in
                if let deques = self.deques.withLock({ $0.take() }) {
                    unsafe Owner(worker: self, crew: crew, executor: executor, deques: deques).run()
                }
            }
        )
    }
}

extension Thread.Executor.Stealing.Worker {

    func steal(contended: inout Bool) -> UnownedJob? {
        var candidate: Executor.Job.Band? = .interactive
        while let band = candidate {
            switch thieves.read(band, { $0.steal() }) {
            case .stolen(let job):
                return job

            case .lost:
                contended = true
                return nil

            case .empty:
                candidate = band.lower
            }
        }
        return nil
    }
}
