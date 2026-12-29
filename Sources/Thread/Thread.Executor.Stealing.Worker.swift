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
        let exited: CPU.Atomic.Flag

        // SAFETY: a lock, because the worker's thread takes its deques once, when it starts, and has no actor to await them from.
        private let deques: Mutex<Deques?>
        // SAFETY: a lock, because shutdown() and deinit are synchronous; whichever comes first takes the handle out.
        private let handle: Mutex<Kernel.Thread.Handle?>

        init(id: Index<Kernel.Thread>) {
            self.id = id
            let deques = Deques { _ in
                Queue::Queue<UnownedJob>.DoubleEnded.Stealing(capacity: Index<UnownedJob>.Count(1024))
            }
            self.thieves = Bands { band in deques[band].thief }
            self.deques = Mutex(deques)
            self.handle = Mutex(nil)
            self.exited = .init()
        }
    }
}

extension Thread.Executor.Stealing.Worker {

    typealias Deques = Thread.Executor.Stealing.Bands<Queue::Queue<UnownedJob>.DoubleEnded.Stealing>

    func start(
        crew: Thread.Executor.Stealing.Crew,
        executor: UnownedTaskExecutor,
        thread: Kernel.Thread.Spawn.Options
    ) {
        var started: Kernel.Thread.Handle? = Kernel.Thread.trap(thread, crew) { crew in
            guard let deques = self.deques.withLock({ $0.take() }) else { return }
            unsafe Owner(worker: self, crew: crew, executor: executor, deques: deques).run()
        }
        handle.withLock { $0 = started.take() }
    }

    func join() throws(Kernel.Thread.Error) {
        try handle.withLock({ $0.take() })?.join()
    }

    func detach() {
        #if os(Windows)
            handle.withLock({ $0.take() })?.detach()
        #else
            do throws(Kernel.Thread.Error) {
                try handle.withLock({ $0.take() })?.detach()
            } catch {
            }
        #endif
    }
}

extension Thread.Executor.Stealing.Worker {

    func steal(contended: inout Bool) -> UnownedJob? {
        var candidate: Executor.Job.Band? = .interactive
        while let band = candidate {
            switch thieves[band].steal() {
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
