#if os(Windows)

    public import Executor
    public import Kernel_Thread
    public import Microsoft_Windows_32_Message

    extension Thread.Executor {

        // SAFETY: handle is written in init before the executor is shared, then taken only while the lock is held, or in deinit, when no other reference is left.
        public final class Message: SerialExecutor, @unchecked Sendable {
            public let hops = Executor::Executor.Hop.Count()

            private let donated: Donated
            private let owns: Bool
            // SAFETY: a lock, not an actor: shutdown() is synchronous and may be called from any thread; it guards only the one take of handle.
            private let lock: Thread.Executor.Wait.Condvar
            private var handle: Kernel.Thread.Handle?

            private init(
                owns: Bool,
                takes: @escaping @Sendable (Microsoft.Windows32.Message) -> Bool,
                idle: @escaping @Sendable () -> Bool
            ) {
                self.donated = .init(name: "Thread.Executor.Message", message: .init(takes: takes, idle: idle))
                self.owns = owns
                self.lock = .init()
                self.handle = nil
            }

            public convenience init(
                takes: @escaping @Sendable (Microsoft.Windows32.Message) -> Bool = { _ in false },
                idle: @escaping @Sendable () -> Bool = { false }
            ) {
                self.init(owns: false, takes: takes, idle: idle)
            }

            public convenience init(
                thread: Kernel.Thread.Spawn.Options,
                takes: @escaping @Sendable (Microsoft.Windows32.Message) -> Bool = { _ in false },
                idle: @escaping @Sendable () -> Bool = { false }
            ) {
                self.init(owns: true, takes: takes, idle: idle)
                let executor = unsafe asUnownedSerialExecutor()
                self.handle = unsafe Kernel.Thread.trap(
                    thread.named("executor"),
                    Ownership.Retained<Thread.Executor.Donated>(donated)
                ) { retained in
                    let donated = retained.consume()
                    unsafe donated.run(until: { false }, as: executor)
                    unsafe donated.shutdown(as: executor)
                }
            }

            deinit {
                guard let handle = handle.take() else { return }
                donated.finish()
                handle.detach()
            }
        }
    }

    extension Thread.Executor.Message {

        public func enqueue(_ job: consuming ExecutorJob) {
            enqueue(UnownedJob(job))
        }

        public func enqueue(_ job: UnownedJob) {
            hops.record()
            donated.push(job)
        }

        public func asUnownedSerialExecutor() -> UnownedSerialExecutor {
            unsafe UnownedSerialExecutor(ordinary: self)
        }

        public func enqueue<Kept: _Concurrency::Clock>(
            _ job: consuming ExecutorJob,
            after delay: Kept.Duration,
            tolerance: Kept.Duration? = nil,
            clock: Kept
        ) {
            hops.record()
            donated.schedule(UnownedJob(job), at: .init(after: delay, clock: clock), tolerance: Thread.Executor.Timed.Instant.tolerance(tolerance))
        }

        public func enqueue<Kept: _Concurrency::Clock>(
            _ job: consuming ExecutorJob,
            at instant: Kept.Instant,
            tolerance: Kept.Duration? = nil,
            clock: Kept
        ) {
            hops.record()
            donated.schedule(UnownedJob(job), at: .init(at: instant, clock: clock), tolerance: Thread.Executor.Timed.Instant.tolerance(tolerance))
        }

        public var timed: Thread.Executor.Timed.Count { donated.timed }

        public var runtime: Executor.Runtime { donated.runtime }

        public var exit: Int32? { donated.exit }

        @discardableResult
        public func run() -> Int32? {
            run(until: { false })
        }

        @discardableResult
        public func run(until condition: () -> Bool) -> Int32? {
            precondition(!owns, "Thread.Executor.Message: run() belongs to the thread the executor started")
            return unsafe donated.run(until: condition, as: asUnownedSerialExecutor())
        }

        public func stop() {
            if owns {
                donated.finish()
            } else {
                donated.stop()
            }
        }

        public func shutdown() {
            guard owns else { return unsafe donated.shutdown(as: asUnownedSerialExecutor()) }
            var taken: Kernel.Thread.Handle? = nil
            lock.withLock { taken = handle.take() }
            guard let handle = taken else { return }
            donated.finish()
            if handle.isCurrent {
                handle.detach()
            } else {
                do throws(Kernel.Thread.Error) {
                    try handle.join()
                } catch {
                    preconditionFailure("Thread.Executor.Message: the join of its thread failed: \(error)")
                }
            }
        }

        public func isIsolatingCurrentContext() -> Bool? {
            donated.isIsolating
        }

        public func checkIsolated() {
            guard donated.isIsolating else {
                preconditionFailure(
                    "Thread.Executor.Message: expected current thread to be the thread that runs the executor"
                )
            }
        }
    }

    @_spi(ExperimentalScheduling) public import _Concurrency

    @_spi(ExperimentalScheduling) extension Thread.Executor.Message: SchedulingExecutor {}

#endif
