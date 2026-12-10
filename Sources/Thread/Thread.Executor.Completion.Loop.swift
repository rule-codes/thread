import Index
import Queue
#if !os(Windows)

    extension Thread.Executor.Completion {

        @safe
        final class Loop {

            var jobs: Queue::Queue<UnownedJob>
            var drainBuffer: Queue::Queue<UnownedJob>
            let queueLock: Kernel.Thread.Mutex
            var kernel: Kernel.Completion?
            let kernelWakeup: Kernel.Wakeup.Channel
            let shutdown: Executor::Executor.Shutdown.Flag

            var exited: Bool
            let maxCompletionsPerPoll: Int
            let tick:
                (
                    () throws(Kernel.Completion.Error) -> UnsafeBufferPointer<
                        Kernel.Completion.Event
                    >
                ) -> Outcome

            unowned var executor: Thread.Executor.Completion?

            init(
                kernel: consuming Kernel.Completion,
                maxCompletionsPerPoll: Int,
                tick:
                    @escaping (
                        () throws(Kernel.Completion.Error) -> UnsafeBufferPointer<
                            Kernel.Completion.Event
                        >
                    ) -> Outcome
            ) {
                self.jobs = .init(minimumCapacity: Index<UnownedJob>.Count(64))
                self.drainBuffer = .init(minimumCapacity: Index<UnownedJob>.Count(64))
                self.queueLock = .init()
                self.kernelWakeup = kernel.wakeup
                self.kernel = consume kernel
                self.shutdown = .init()
                self.exited = false
                self.maxCompletionsPerPoll = maxCompletionsPerPoll
                unsafe self.tick = tick
                self.executor = nil
            }

            deinit {
                if let k = kernel.take() {
                    k.close()
                }
            }
        }
    }

    extension Thread.Executor.Completion.Loop {

        func end() {
            shutdown.set()
            kernelWakeup.wake()
        }

        func run() {
            var eventBuffer: [Kernel.Completion.Event] = []
            eventBuffer.reserveCapacity(maxCompletionsPerPoll)

            while !shutdown.isSet {
                drainJobs()
                if shutdown.isSet { break }

                guard let k = kernel.take() else {
                    preconditionFailure("Kernel completion storage is non-nil while the run loop is active")
                }
                eventBuffer.removeAll(keepingCapacity: true)
                let waitError: Kernel.Completion.Error?
                do throws(Kernel.Completion.Error) {

                    _ = try k.flush()
                    k.drain { event in
                        eventBuffer.append(event)
                    }
                    if eventBuffer.isEmpty {
                        k.notification?.wait()
                        k.drain { event in
                            eventBuffer.append(event)
                        }
                    }
                    waitError = nil
                } catch {
                    waitError = error
                }
                kernel = consume k

                if shutdown.isSet { break }

                let outcome = eventBuffer.withUnsafeBufferPointer { base in
                    unsafe tick {
                        () throws(Kernel.Completion.Error) -> UnsafeBufferPointer<
                            Kernel.Completion.Event
                        > in
                        if let waitError { throw waitError }
                        return unsafe UnsafeBufferPointer<Kernel.Completion.Event>(
                            start: base.baseAddress,
                            count: base.count
                        )
                    }
                }
                if case .halt = outcome {
                    shutdown.set()
                    break
                }
            }

            drainJobs(publishLoopExitedIfEmpty: true)
        }

        private func drainJobs(publishLoopExitedIfEmpty: Bool = false) {
            while true {
                let isEmpty: Bool = queueLock.withLock {
                    swap(&jobs, &drainBuffer)
                    if publishLoopExitedIfEmpty && drainBuffer.isEmpty {

                        exited = true
                    }
                    return drainBuffer.isEmpty
                }
                guard !isEmpty else { return }
                while let job = drainBuffer.dequeue() {
                    guard let executor else { return }
                    unsafe job.runSynchronously(on: executor.asUnownedSerialExecutor())
                }
            }
        }
    }

#endif
