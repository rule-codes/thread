#if os(Windows)
    public import Executor
    public import Kernel_Thread
    @_spi(ExperimentalScheduling) public import _Concurrency

    extension Thread.Executor {

        // SAFETY: every stored property is let; core guards its state with a lock, and the timer's calls are thread-safe.
        public final class System: TaskExecutor, @unchecked Sendable {
            public let hops = Executor::Executor.Hop.Count()

            private let core: Core
            private let timer: Kernel.Thread.Pool.Timer

            public init(
                pool: consuming Kernel.Thread.Pool = .shared,
                in environment: Kernel.Thread.Pool.Environment = .init()
            ) {
                precondition(
                    environment.cleanup == nil,
                    "Thread.Executor.System: a cleanup group could drop its jobs; the executor waits for them itself"
                )
                let core = Core(pool: pool, environment: environment)
                self.core = core
                self.timer = core.timer()
                unsafe core.adopt(UnownedTaskExecutor(ordinary: self))
            }

            deinit {
                core.shutdown()
            }
        }
    }

    extension Thread.Executor.System {

        public func enqueue(_ job: consuming ExecutorJob) {
            enqueue(UnownedJob(job))
        }

        public func enqueue(_ job: UnownedJob) {
            hops.record()
            core.enqueue(job)
        }

        public var timed: Thread.Executor.Timed.Count { core.tally }

        public func enqueue<Kept: _Concurrency::Clock>(
            _ job: consuming ExecutorJob,
            after delay: Kept.Duration,
            tolerance: Kept.Duration? = nil,
            clock: Kept
        ) {
            schedule(UnownedJob(job), at: .init(after: delay, clock: clock), tolerance: Thread.Executor.Timed.Instant.tolerance(tolerance))
        }

        public func enqueue<Kept: _Concurrency::Clock>(
            _ job: consuming ExecutorJob,
            at instant: Kept.Instant,
            tolerance: Kept.Duration? = nil,
            clock: Kept
        ) {
            schedule(UnownedJob(job), at: .init(at: instant, clock: clock), tolerance: Thread.Executor.Timed.Instant.tolerance(tolerance))
        }

        private func schedule(_ job: UnownedJob, at instant: Thread.Executor.Timed.Instant, tolerance: Swift.Duration) {
            hops.record()
            core.schedule(job, at: instant, tolerance: tolerance) { delay in
                timer.schedule(after: delay)
            }
        }

        public func asUnownedTaskExecutor() -> UnownedTaskExecutor {
            unsafe UnownedTaskExecutor(ordinary: self)
        }
    }

    extension Thread.Executor.System {

        public func isIsolatingCurrentContext() -> Bool? {
            core.isCurrent
        }

        public func check() {
            guard core.isCurrent else {
                preconditionFailure("Thread.Executor.System: current thread is not running one of the executor's jobs")
            }
        }

        public func shutdown() {
            core.shutdown()
        }

        public var runtime: Executor::Executor.Runtime { core.runtime }
    }

    @_spi(ExperimentalScheduling) extension Thread.Executor.System: SchedulingExecutor {}
#endif
