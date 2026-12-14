import CPU
import Executor
import Stack_Atomic
import Synchronization
#if os(macOS) || os(iOS) || os(tvOS) || os(watchOS) || os(visionOS)
    import Dispatch
#endif

extension Thread.Executor {

    public final class Main: SerialExecutor, Sendable {
        public let hops = Executor::Executor.Hop.Count()

        #if !(os(macOS) || os(iOS) || os(tvOS) || os(watchOS) || os(visionOS))
            private let inbox: Thread.Executor.Wait.Inbox
            private let _shutdown: CPU.Atomic.Flag
            private let _stopped: Atomic<Bool>
            private let _isRunning: Atomic<Bool>
            // swift-linter:disable:next lock without reason
            // REASON: the queue outlives one run(until:); only the one thread that runs it and shutdown() take the lock, never around a job, so it is not contended.
            private let queue: Mutex<Executor.Job.Priority>
        #endif

        private init() {
            #if !(os(macOS) || os(iOS) || os(tvOS) || os(watchOS) || os(visionOS))
                self.inbox = .init()
                self._shutdown = .init()
                self._stopped = .init(false)
                self._isRunning = .init(false)
                self.queue = .init(.init())
            #endif
        }
    }
}

extension Thread.Executor.Main {

    public static let shared: Thread.Executor.Main = .init()
}

extension Thread.Executor.Main {
    public func enqueue(_ job: consuming ExecutorJob) {
        hops.record()
        let unowned = UnownedJob(job)
        #if os(macOS) || os(iOS) || os(tvOS) || os(watchOS) || os(visionOS)
            DispatchQueue.main.async {
                unsafe unowned.runSynchronously(
                    on: self.asUnownedSerialExecutor()
                )
            }
        #else
            if inbox.push(unowned) { return }

            assertionFailure(
                "Thread.Executor.Main.enqueue(_:) after shutdown(): job abandoned — its continuation will never resume"
            )
        #endif
    }

    public func asUnownedSerialExecutor() -> UnownedSerialExecutor {
        unsafe UnownedSerialExecutor(ordinary: self)
    }
}

#if !(os(macOS) || os(iOS) || os(tvOS) || os(watchOS) || os(visionOS))
    extension Thread.Executor.Main {

        public func run() {
            run(until: { false })
        }

        public func run(until condition: () -> Bool) {
            let entered = _isRunning.compareExchange(
                expected: false,
                desired: true,
                ordering: .sequentiallyConsistent
            ).exchanged
            precondition(entered, "Thread.Executor.Main: run() is already running, nested or on another thread")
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
#endif
