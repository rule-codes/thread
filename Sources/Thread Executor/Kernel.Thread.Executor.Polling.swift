#if !os(Windows)

    extension Kernel.Thread.Executor {

        @safe
        // swift-linter:disable:next unchecked sendable without reason
        // REASON: loop is let and its queue is guarded by its own lock; threadHandle is written in init before the executor is shared, then read and taken only while loop.queueLock is held, or in deinit, when no other reference is left.
        public final class Polling: SerialExecutor, TaskExecutor, @unchecked Sendable {

            let loop: Loop
            private var threadHandle: Kernel.Thread.Handle?

            public init(
                source: consuming Kernel.Event.Source,
                maxEventsPerPoll: Cardinal = 256,
                priority: Kernel.Thread.Executor.Priority = .ignored,
                tick:
                    sending @escaping (
                        () throws(Kernel.Event.Driver.Error) -> UnsafeBufferPointer<Kernel.Event>
                    ) -> Outcome
            ) {
                let loop = unsafe Loop(
                    source: consume source,
                    maxEventsPerPoll: Int(clamping: maxEventsPerPoll),
                    priorityTracking: priority == .tracked,
                    tick: tick
                )
                self.loop = loop
                self.threadHandle = nil
                loop.executor = self
                self.threadHandle = unsafe Kernel.Thread.trap(
                    Ownership.Transfer.Retained<Kernel.Thread.Executor.Polling.Loop>.Outgoing(loop)
                ) { retained in
                    retained.consume().run()
                }
            }

            @available(
                *,
                deprecated,
                message: "rewrite: Kernel.Thread.Executor.Polling(source: $0, maxEventsPerPoll: Cardinal(UInt($1)), priority: $2 ? .tracked : .ignored, tick: $3)"
            )
            @_disfavoredOverload
            public convenience init(
                source: consuming Kernel.Event.Source,
                maxEventsPerPoll: some BinaryInteger = 256,
                priorityTracking: Bool = false,
                tick:
                    sending @escaping (
                        () throws(Kernel.Event.Driver.Error) -> UnsafeBufferPointer<Kernel.Event>
                    ) -> Outcome
            ) {
                unsafe self.init(
                    source: source,
                    maxEventsPerPoll: Cardinal(UInt(maxEventsPerPoll)),
                    priority: priorityTracking ? .tracked : .ignored,
                    tick: tick
                )
            }

            /// Ends the thread once its queue is empty, without waiting for it.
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

    extension Kernel.Thread.Executor.Polling {
        public func enqueue(_ job: consuming ExecutorJob) {
            enqueue(UnownedJob(job))
        }

        public func enqueue(_ job: UnownedJob) {

            // WHY: The job may be the last thing that holds this executor: once it is in the queue the thread can
            // run it and this executor can go, so the loop is held here and `self` is not read again.
            let loop = self.loop
            let runInline: Bool = loop.queueLock.withLock {
                guard !loop.exited else { return true }
                loop.jobs.enqueue(job)
                return false
            }
            if runInline {
                run(job)
            } else {
                loop.waitSource.wakeup.wake()
            }
        }

        public func asUnownedSerialExecutor() -> UnownedSerialExecutor {
            unsafe UnownedSerialExecutor(ordinary: self)
        }

        /// Runs a job here, on this executor.
        func run(_ job: UnownedJob) {
            unsafe Kernel.Thread.Executor.runJob(
                job,
                onSerial: asUnownedSerialExecutor(),
                priorityTracking: loop.priorityTracking
            )
        }
    }

    extension Kernel.Thread.Executor.Polling {

        /// Whether this is the executor's thread; nil once `shutdown()` has taken the thread's handle.
        public func isIsolatingCurrentContext() -> Bool? {
            loop.queueLock.withLock { threadHandle?.isCurrent }
        }

        // swift-linter:disable:next compound identifier
        // REASON: witness of SerialExecutor.checkIsolated(), a requirement of the standard library.
        public func checkIsolated() {
            guard isIsolatingCurrentContext() == true else {
                preconditionFailure(
                    "Kernel.Thread.Executor.Polling: expected current thread to be the executor's thread"
                )
            }
        }
    }

    extension Kernel.Thread.Executor.Polling {
        public func asUnownedTaskExecutor() -> UnownedTaskExecutor {
            unsafe UnownedTaskExecutor(ordinary: self)
        }
    }

    extension Kernel.Thread.Executor.Polling {

        public var source: Kernel.Event.Source {
            _read { yield loop.waitSource.source }
            _modify { yield &loop.waitSource.source }
        }
    }

    extension Kernel.Thread.Executor.Polling {

        /// Ends the thread once its queue is empty and waits for it; a second call does nothing.
        public func shutdown() {
            loop.end()
            var taken: Kernel.Thread.Handle? = nil
            loop.queueLock.withLock { taken = threadHandle.take() }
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
