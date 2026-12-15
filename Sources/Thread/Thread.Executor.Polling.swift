public import Kernel_Event
import Kernel_Thread

#if !os(Windows)

    extension Thread.Executor {

        @safe
        // swift-linter:disable:next unchecked sendable without reason
        // REASON: loop is let and its inbox is lock-free; threadHandle is written in init before the executor is shared, then taken only while handleLock is held, or in deinit, when no other reference is left.
        public final class Polling: SerialExecutor, TaskExecutor, @unchecked Sendable {
            public let hops = Executor::Executor.Hop.Count()

            let loop: Loop
            private var threadHandle: POSIX.Kernel.Thread.Handle?
            // swift-linter:disable:next lock without reason
            // REASON: guards only threadHandle, which shutdown takes from any thread; no enqueue takes it.
            private let handleLock: POSIX.Kernel.Thread.Mutex

            public init(
                source: consuming POSIX.Kernel.Event.Source,
                maxEventsPerPoll: Cardinal = 256,
                override: Thread.Executor.Override = .ignored,
                tick: sending @escaping (((Span<POSIX.Kernel.Event>) -> Void) throws(POSIX.Kernel.Event.Driver.Error) -> Void) -> Outcome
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
                self.threadHandle = unsafe POSIX.Kernel.Thread.trap(
                    Ownership.Retained<Thread.Executor.Polling.Loop>(loop)
                ) { retained in
                    retained.consume().run()
                }
            }

            deinit {
                guard let handle = threadHandle.take() else { return }
                loop.end()

                do throws(POSIX.Kernel.Thread.Error) {
                    try handle.detach()
                } catch {
                }
            }
        }
    }

    extension Thread.Executor.Polling {
        public func enqueue(_ job: consuming ExecutorJob) {
            enqueue(UnownedJob(job))
        }

        public func enqueue(_ job: UnownedJob) {
            hops.record()

            guard loop.push(job) else {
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
            guard loop.schedule(job, at: instant, tolerance: tolerance) else {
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

        // swift-linter:disable:next compound identifier
        // REASON: witness of SerialExecutor.checkIsolated(), a requirement of the standard library.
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

        public var source: POSIX.Kernel.Event.Source {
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
            var taken: POSIX.Kernel.Thread.Handle? = nil
            handleLock.withLock { taken = threadHandle.take() }
            if let handle = taken {
                if handle.isCurrent {

                    do throws(POSIX.Kernel.Thread.Error) {
                        try handle.detach()
                    } catch {
                    }
                } else {

                    do throws(POSIX.Kernel.Thread.Error) {
                        try handle.join()
                    } catch {
                    }
                }
            }
        }
    }

#endif
