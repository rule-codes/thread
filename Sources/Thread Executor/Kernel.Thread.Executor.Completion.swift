#if !os(Windows)

    extension Kernel.Thread.Executor {

        @safe
        // swift-linter:disable:next unchecked sendable without reason
        // REASON: loop is let and its queue is guarded by its own lock; threadHandle is written in init before the executor is shared, then read and taken only while loop.queueLock is held, or in deinit, when no other reference is left.
        public final class Completion: SerialExecutor, TaskExecutor, @unchecked Sendable {

            let loop: Loop
            private var threadHandle: Kernel.Thread.Handle?

            public init(
                kernel: consuming Kernel.Completion,
                maxCompletionsPerPoll: Cardinal = 256,
                tick:
                    sending @escaping (
                        () throws(Kernel.Completion.Error) -> UnsafeBufferPointer<
                            Kernel.Completion.Event
                        >
                    ) -> Outcome
            ) {
                let loop = unsafe Loop(
                    kernel: consume kernel,
                    maxCompletionsPerPoll: Int(clamping: maxCompletionsPerPoll),
                    tick: tick
                )
                self.loop = loop
                self.threadHandle = nil
                loop.executor = self
                self.threadHandle = unsafe Kernel.Thread.trap(
                    Ownership.Transfer.Retained<Kernel.Thread.Executor.Completion.Loop>.Outgoing(loop)
                ) { retained in
                    retained.consume().run()
                }
            }

            @available(
                *,
                deprecated,
                message: "rewrite: Kernel.Thread.Executor.Completion(kernel: $0, maxCompletionsPerPoll: Cardinal(UInt($1)), tick: $2)"
            )
            @_disfavoredOverload
            public convenience init(
                kernel: consuming Kernel.Completion,
                maxCompletionsPerPoll: some BinaryInteger,
                tick:
                    sending @escaping (
                        () throws(Kernel.Completion.Error) -> UnsafeBufferPointer<
                            Kernel.Completion.Event
                        >
                    ) -> Outcome
            ) {
                unsafe self.init(
                    kernel: kernel,
                    maxCompletionsPerPoll: Cardinal(UInt(maxCompletionsPerPoll)),
                    tick: tick
                )
            }

            /// Ends the thread once its queue is empty, without waiting for it; the kernel is closed when the
            /// loop is let go.
            deinit {
                guard let thread = threadHandle.take() else { return }
                loop.end()

                do throws(Kernel.Thread.Error) {
                    try thread.detach()
                } catch {
                }
            }
        }
    }

    extension Kernel.Thread.Executor.Completion {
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
                unsafe job.runSynchronously(on: asUnownedSerialExecutor())
            } else {
                loop.kernelWakeup.wake()
            }
        }

        public func asUnownedSerialExecutor() -> UnownedSerialExecutor {
            unsafe UnownedSerialExecutor(ordinary: self)
        }
    }

    extension Kernel.Thread.Executor.Completion {

        /// Whether this is the executor's thread; nil once `shutdown()` has taken the thread's handle.
        public func isIsolatingCurrentContext() -> Bool? {
            loop.queueLock.withLock { threadHandle?.isCurrent }
        }

        // swift-linter:disable:next compound identifier
        // REASON: witness of SerialExecutor.checkIsolated(), a requirement of the standard library.
        public func checkIsolated() {
            guard isIsolatingCurrentContext() == true else {
                preconditionFailure(
                    "Kernel.Thread.Executor.Completion: expected current thread to be the executor's thread"
                )
            }
        }
    }

    extension Kernel.Thread.Executor.Completion {
        public func asUnownedTaskExecutor() -> UnownedTaskExecutor {
            unsafe UnownedTaskExecutor(ordinary: self)
        }
    }

    extension Kernel.Thread.Executor.Completion {

        // swift-format-ignore: NeverForceUnwrap
        public var kernel: Kernel.Completion {
            _read { yield loop.kernel! }
            _modify { yield &loop.kernel! }
        }
    }

    extension Kernel.Thread.Executor.Completion {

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
