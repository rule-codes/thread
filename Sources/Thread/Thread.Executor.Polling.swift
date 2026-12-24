#if !os(Windows)

    public import Kernel_Event
    public import Kernel_Thread

    extension Thread.Executor {

        @safe
        // SAFETY: loop is let and its inbox is lock-free; threadHandle is written in init before the executor is shared, then taken only while handleLock is held, or in deinit, when no other reference is left.
        public final class Polling: SerialExecutor, TaskExecutor, @unchecked Sendable {
            public let hops = Executor::Executor.Hop.Count()

            package let loop: Loop
            private var threadHandle: Kernel.Thread.Handle?
            // SAFETY: guards only threadHandle, which shutdown takes from any thread; no enqueue takes it.
            private let handleLock: Kernel.Thread.Mutex

            public init(
                source: consuming Kernel.Event.Source,
                maxEventsPerPoll: Cardinal = 256,
                override: Thread.Executor.Override = .ignored,
                thread: Kernel.Thread.Spawn.Options = .init(),
                tick: sending @escaping (((Span<Kernel.Event>) -> Void) throws(Kernel.Event.Driver.Error) -> Void) -> Outcome
            ) {
                let loop = Loop(
                    source: consume source,
                    maxEventsPerPoll: Int(clamping: maxEventsPerPoll),
                    followsOverride: override == .tracked,
                    tick: tick
                )
                self.loop = loop
                self.threadHandle = nil
                self.handleLock = .init()
                loop.executor = self
                self.threadHandle = unsafe Kernel.Thread.trap(
                    thread.named("polling"),
                    Ownership.Retained<Thread.Executor.Polling.Loop>(loop)
                ) { retained in
                    retained.consume().run()
                }
            }

            deinit {
                guard let handle = threadHandle.take() else { return }

                do throws(Kernel.Thread.Error) {
                    try handle.detach()
                } catch {
                }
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

        public var source: Kernel.Event.Source {
            _read { yield loop.waitSource.source }
            _modify { yield &loop.waitSource.source }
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
            var taken: Kernel.Thread.Handle? = nil
            handleLock.withLock { taken = threadHandle.take() }
            if let handle = taken {
                if handle.isCurrent {

                    do throws(Kernel.Thread.Error) {
                        try handle.detach()
                    } catch {
                    }
                } else {

                    do throws(Kernel.Thread.Error) {
                        try handle.join()
                    } catch {
                    }
                }
            }
        }
    }

#endif
