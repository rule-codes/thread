#if !os(Windows)

    extension Thread.Executor {

        @safe
        // swift-linter:disable:next unchecked sendable without reason
        // REASON: loop is let and its inbox is lock-free; threadHandle is written in init before the executor is shared, then read and taken only while handleLock is held, or in deinit, when no other reference is left.
        public final class Completion: SerialExecutor, TaskExecutor, @unchecked Sendable {
            public let hops = Executor::Executor.Hop.Count()

            let loop: Loop
            private var threadHandle: Kernel.Thread.Handle?
            // swift-linter:disable:next lock without reason
            // REASON: guards only threadHandle, which shutdown takes and isIsolatingCurrentContext reads from other threads; no enqueue takes it.
            private let handleLock: Kernel.Thread.Mutex

            public init(
                kernel: consuming Kernel.Completion,
                maxCompletionsPerPoll: Cardinal = 256,
                tick: sending @escaping (((Span<Kernel.Completion.Event>) -> Void) throws(Kernel.Completion.Error) -> Void) -> Outcome
            ) {
                let loop = Loop(
                    kernel: consume kernel,
                    maxCompletionsPerPoll: Int(clamping: maxCompletionsPerPoll),
                    tick: tick
                )
                self.loop = loop
                self.threadHandle = nil
                self.handleLock = .init()
                loop.executor = self
                self.threadHandle = unsafe Kernel.Thread.trap(
                    Ownership.Retained<Thread.Executor.Completion.Loop>(loop)
                ) { retained in
                    retained.consume().run()
                }
            }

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

    extension Thread.Executor.Completion {
        public func enqueue(_ job: consuming ExecutorJob) {
            enqueue(UnownedJob(job))
        }

        public func enqueue(_ job: UnownedJob) {
            hops.record()

            if !loop.push(job) {
                unsafe job.runSynchronously(on: asUnownedSerialExecutor())
            }
        }

        public func asUnownedSerialExecutor() -> UnownedSerialExecutor {
            unsafe UnownedSerialExecutor(ordinary: self)
        }
    }

    extension Thread.Executor.Completion {

        public func isIsolatingCurrentContext() -> Bool? {
            handleLock.withLock { threadHandle?.isCurrent }
        }

        // swift-linter:disable:next compound identifier
        // REASON: witness of SerialExecutor.checkIsolated(), a requirement of the standard library.
        public func checkIsolated() {
            guard isIsolatingCurrentContext() == true else {
                preconditionFailure(
                    "Thread.Executor.Completion: expected current thread to be the executor's thread"
                )
            }
        }
    }

    extension Thread.Executor.Completion {
        public func asUnownedTaskExecutor() -> UnownedTaskExecutor {
            unsafe UnownedTaskExecutor(ordinary: self)
        }
    }

    extension Thread.Executor.Completion {

        // swift-format-ignore: NeverForceUnwrap
        public var kernel: Kernel.Completion {
            _read { yield loop.kernel! }
            _modify { yield &loop.kernel! }
        }
    }

    extension Thread.Executor.Completion {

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
