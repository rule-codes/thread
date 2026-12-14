#if !os(Windows)

    extension Thread.Executor {

        @safe
        // swift-linter:disable:next unchecked sendable without reason
        // REASON: loop is let and its inbox is lock-free; threadHandle is written in init before the executor is shared, then read and taken only while handleLock is held, or in deinit, when no other reference is left.
        public final class Polling: SerialExecutor, TaskExecutor, @unchecked Sendable {
            public let hops = Executor::Executor.Hop.Count()

            let loop: Loop
            private var threadHandle: Kernel.Thread.Handle?
            // swift-linter:disable:next lock without reason
            // REASON: guards only threadHandle, which shutdown takes and isIsolatingCurrentContext reads from other threads; no enqueue takes it.
            private let handleLock: Kernel.Thread.Mutex

            public init(
                source: consuming Kernel.Event.Source,
                maxEventsPerPoll: Cardinal = 256,
                priority: Thread.Executor.Priority = .ignored,
                tick: sending @escaping (((Span<Kernel.Event>) -> Void) throws(Kernel.Event.Driver.Error) -> Void) -> Outcome
            ) {
                let loop = Loop(
                    source: consume source,
                    maxEventsPerPoll: Int(clamping: maxEventsPerPoll),
                    priorityTracking: priority == .tracked,
                    tick: tick
                )
                self.loop = loop
                self.threadHandle = nil
                self.handleLock = .init()
                loop.executor = self
                self.threadHandle = unsafe Kernel.Thread.trap(
                    Ownership.Retained<Thread.Executor.Polling.Loop>(loop)
                ) { retained in
                    retained.consume().run()
                }
            }

            deinit {
                guard let handle = threadHandle.take() else { return }
                loop.end()

                do throws(Kernel.Thread.Error) {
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

            if !loop.push(job) {
                run(job)
            }
        }

        public func asUnownedSerialExecutor() -> UnownedSerialExecutor {
            unsafe UnownedSerialExecutor(ordinary: self)
        }

        func run(_ job: UnownedJob) {
            unsafe Thread.Executor.runJob(
                job,
                onSerial: asUnownedSerialExecutor(),
                priorityTracking: loop.priorityTracking
            )
        }
    }

    extension Thread.Executor.Polling {

        public func isIsolatingCurrentContext() -> Bool? {
            handleLock.withLock { threadHandle?.isCurrent }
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

        public var source: Kernel.Event.Source {
            _read { yield loop.waitSource.source }
            _modify { yield &loop.waitSource.source }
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
