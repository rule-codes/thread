#if os(Windows)

    public import Executor
    public import Kernel_Thread
    public import Microsoft_Windows_32_Message

    extension Thread.Executor {

        public final class Message: SerialExecutor {
            public let hops = Executor::Executor.Hop.Count()

            private let donated: Donated
            private let owns: Bool
            private let handle: Thread.Executor.Handle

            private init(
                owns: Bool,
                takes: @escaping @Sendable (Microsoft.Windows32.Message) -> Bool,
                idle: @escaping @Sendable () -> Bool
            ) {
                self.donated = .init(name: "Thread.Executor.Message", message: .init(takes: takes, idle: idle))
                self.owns = owns
                self.handle = Thread.Executor.Handle()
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
                handle.keep(
                    Kernel.Thread.trap(thread.named("executor"), donated) { donated in
                        do throws(Thread.Executor.Error) {
                            try unsafe donated.run(until: { false }, as: executor)
                        } catch {
                        }
                        unsafe donated.shutdown(as: executor)
                    }
                )
            }

            deinit {
                handle.detach()
                if owns { donated.finish() }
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
        public func run() throws(Thread.Executor.Error) -> Int32? {
            try run(until: { false })
        }

        @discardableResult
        public func run(until condition: () -> Bool) throws(Thread.Executor.Error) -> Int32? {
            guard !owns else { throw .running }
            return try unsafe donated.run(until: condition, as: asUnownedSerialExecutor())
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
            donated.finish()
            handle.join()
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
