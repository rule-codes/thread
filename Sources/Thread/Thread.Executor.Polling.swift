#if !os(Windows)

    public import Kernel_Event
    public import Kernel_Thread
    import Synchronization

    extension Thread.Executor {

        public final class Polling: SerialExecutor, TaskExecutor {
            public let hops = Executor::Executor.Hop.Count()

            package let loop: Loop
            private let handle: Thread.Executor.Handle

            public init(
                source: consuming sending Kernel.Event.Source,
                maxEventsPerPoll: Cardinal = 256,
                override: Thread.Executor.Override = .ignored,
                thread: Kernel.Thread.Spawn.Options = .init(),
                tick: sending @escaping (((Span<Kernel.Event>) -> Void) throws(Kernel.Event.Driver.Error) -> Void) -> Outcome
            ) {
                self.loop = Loop(source: consume source, followsOverride: override == .tracked)
                self.handle = Thread.Executor.Handle()
                let owner = Loop.Owner(
                    loop: loop,
                    executor: self,
                    maxEventsPerPoll: maxEventsPerPoll,
                    tick: tick
                )
                handle.keep(Kernel.Thread.trap(thread.named("polling"), owner) { owner in owner.run() })
            }

            deinit {
                handle.detach()
                loop.end()
            }
        }
    }

    extension Thread.Executor.Polling {
        public func enqueue(_ job: consuming ExecutorJob) {
            enqueue(UnownedJob(job))
        }

        public func enqueue(_ job: UnownedJob) {
            hops.record()

            guard Thread.Executor.holding(loop, { loop.push(job) }) else {
                preconditionFailure(
                    "Thread.Executor.Polling.enqueue(_:) after shutdown() closed its inbox: the job cannot run on the executor's thread"
                )
            }
        }

        package func wake() {
            loop.wake()
        }

        public func asUnownedSerialExecutor() -> UnownedSerialExecutor {
            unsafe UnownedSerialExecutor(ordinary: self)
        }

        public var timed: Thread.Executor.Timed.Count { loop.count }

        public func enqueue<Kept: _Concurrency.Clock>(
            _ job: consuming ExecutorJob,
            after delay: Kept.Duration,
            tolerance: Kept.Duration? = nil,
            clock: Kept
        ) {
            schedule(UnownedJob(job), at: .init(after: delay, clock: clock), tolerance: Thread.Executor.Timed.Instant.tolerance(tolerance))
        }

        public func enqueue<Kept: _Concurrency.Clock>(
            _ job: consuming ExecutorJob,
            at instant: Kept.Instant,
            tolerance: Kept.Duration? = nil,
            clock: Kept
        ) {
            schedule(UnownedJob(job), at: .init(at: instant, clock: clock), tolerance: Thread.Executor.Timed.Instant.tolerance(tolerance))
        }

        func schedule(_ job: UnownedJob, at instant: Thread.Executor.Timed.Instant, tolerance: Swift.Duration) {
            hops.record()
            guard Thread.Executor.holding(loop, { loop.schedule(job, at: instant, tolerance: tolerance) }) else {
                preconditionFailure(
                    "Thread.Executor.Polling.enqueue(_:at:tolerance:clock:) after shutdown() closed its inbox: the job cannot run on the executor's thread"
                )
            }
        }

        func run(_ job: UnownedJob) {
            unsafe Thread.Executor.runJob(
                job,
                onSerial: asUnownedSerialExecutor(),
                followsOverride: loop.followsOverride
            )
        }
    }

    extension Thread.Executor.Polling {

        public func isIsolatingCurrentContext() -> Bool? {
            if loop.exited.isSet { return nil }
            return Thread.Executor.Current.slot.value === loop
        }

        public func checkIsolated() {
            guard isIsolatingCurrentContext() == true else {
                preconditionFailure(
                    "Thread.Executor.Polling: expected current thread to be the executor's thread"
                )
            }
        }
    }

    extension Thread.Executor.Polling {
        public func asUnownedTaskExecutor() -> UnownedTaskExecutor {
            unsafe UnownedTaskExecutor(ordinary: self)
        }
    }

    extension Thread.Executor.Polling {

        public func source<Value, Failure: Swift.Error>(
            _ body: (borrowing Kernel.Event.Source) throws(Failure) -> sending Value
        ) throws(Failure) -> sending Value? {
            guard isIsolatingCurrentContext() == true else { return nil }
            return try loop.source.withLock { source throws(Failure) in try body(source.source) }
        }
    }

    extension Thread.Executor.Polling {

        public var runtime: Executor.Runtime {
            if loop.exited.isSet { return .terminated }
            return loop.shutdown.isSet ? .draining : .running
        }
    }

    extension Thread.Executor.Polling {

        public func shutdown() {
            loop.end()
            handle.join()
        }
    }

#endif
