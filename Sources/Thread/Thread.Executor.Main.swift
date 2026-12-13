import CPU
import Index
import Queue
#if os(macOS) || os(iOS) || os(tvOS) || os(watchOS) || os(visionOS)
    import Dispatch
#endif

extension Thread.Executor {

    // swift-linter:disable:next unchecked sendable without reason
    // REASON: on Apple platforms the type stores nothing; elsewhere jobs, _stopped and _isRunning are read and written only while wait's lock is held, drainBuffer is touched only by the one thread inside run(until:), and wait and _shutdown are let.
    public final class Main: SerialExecutor, @unchecked Sendable {
        public let hops = Executor::Executor.Hop.Count()

        #if !(os(macOS) || os(iOS) || os(tvOS) || os(watchOS) || os(visionOS))
            private var jobs: Queue::Queue<UnownedJob>
            private var drainBuffer: Queue::Queue<UnownedJob>

            private let wait: Thread.Executor.Wait.Condvar
            private let _shutdown: CPU.Atomic.Flag
            private var _stopped: Bool
            private var _isRunning: Bool
        #endif

        private init() {
            #if !(os(macOS) || os(iOS) || os(tvOS) || os(watchOS) || os(visionOS))
                self.jobs = .init(minimumCapacity: Index<UnownedJob>.Count(64))
                self.drainBuffer = .init(minimumCapacity: Index<UnownedJob>.Count(64))

                self.wait = .init()
                self._shutdown = .init()
                self._stopped = false
                self._isRunning = false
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
            let accepted: Bool = wait.withLock {
                guard !_shutdown.isSet else { return false }
                jobs.enqueue(unowned)
                return true
            }
            if accepted {
                wait.wake()
                return
            }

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
            let entered: Bool = wait.withLock {
                guard !_isRunning else { return false }
                _isRunning = true
                _stopped = false
                return true
            }
            precondition(entered, "Thread.Executor.Main: run() is already running, nested or on another thread")
            defer { wait.withLock { _isRunning = false } }

            while !_shutdown.isSet {
                if condition() { return }

                let shouldExit = wait.withLock { () -> Bool in

                    while jobs.isEmpty && !_shutdown.isSet && !_stopped {

                        wait.wait()

                    }
                    if _stopped || _shutdown.isSet { return true }
                    swap(&jobs, &drainBuffer)
                    return false
                }

                if shouldExit { return }

                while let job = drainBuffer.dequeue() {
                    unsafe job.runSynchronously(on: asUnownedSerialExecutor())
                }
            }
        }

        public func stop() {
            wait.withLock { _stopped = true }
            wait.wake.all()
        }

        public func shutdown() {
            wait.withLock { _shutdown.set() }
            wait.wake.all()
        }
    }
#endif
