import CPU
import Executor
import Stack_Atomic
import Synchronization

extension Thread.Executor {

    public final class Cooperative: SerialExecutor, Sendable {
        public let hops = Executor::Executor.Hop.Count()

        private let inbox: Thread.Executor.Wait.Inbox
        private let _shutdown: CPU.Atomic.Flag
        private let _stopped: Atomic<Bool>
        private let _isRunning: Atomic<Bool>
        // swift-linter:disable:next lock without reason
        // REASON: the queue outlives one run(until:); only the one thread that runs it and shutdown() take the lock, never around a job, so it is not contended.
        private let queue: Mutex<Executor.Job.Priority>

        public init() {
            self.inbox = .init()
            self._shutdown = .init()
            self._stopped = .init(false)
            self._isRunning = .init(false)
            self.queue = .init(.init())
        }
    }
}

extension Thread.Executor.Cooperative {
    public func enqueue(_ job: consuming ExecutorJob) {
        enqueue(UnownedJob(job))
    }

    public func enqueue(_ job: UnownedJob) {
        hops.record()
        if inbox.push(job) { return }

        assertionFailure(
            "Thread.Executor.Cooperative.enqueue(_:) after shutdown(): job abandoned — its continuation will never resume"
        )
    }

    public func asUnownedSerialExecutor() -> UnownedSerialExecutor {
        unsafe UnownedSerialExecutor(ordinary: self)
    }
}

extension Thread.Executor.Cooperative {

    public func run() {
        run(until: { false })
    }

    public func run(until condition: () -> Bool) {
        let entered = _isRunning.compareExchange(
            expected: false,
            desired: true,
            ordering: .sequentiallyConsistent
        ).exchanged
        precondition(entered, "Thread.Executor.Cooperative: run() is already running, nested or on another thread")
        _stopped.store(false, ordering: .sequentiallyConsistent)
        defer { _isRunning.store(false, ordering: .sequentiallyConsistent) }

        while !isHalted {
            if condition() { return }

            guard let job = next() else {
                inbox.sleep(unless: { isHalted })
                continue
            }
            unsafe job.runSynchronously(on: asUnownedSerialExecutor())
        }
    }

    private func next() -> UnownedJob? {
        queue.withLock { queue in
            var jobs = inbox.jobs.take()
            while let link = jobs.next() {
                queue.push(link.job)
            }
            return queue.pop()
        }
    }

    public func stop() {
        _stopped.store(true, ordering: .sequentiallyConsistent)
        inbox.wake()
    }

    public func shutdown() {
        _shutdown.set()
        while !inbox.jobs.close() {
            _ = inbox.jobs.take()
        }
        queue.withLock { queue in
            while queue.pop() != nil {}
        }
        inbox.wake()
    }

    private var isHalted: Bool {
        _shutdown.isSet || _stopped.load(ordering: .sequentiallyConsistent)
    }
}
