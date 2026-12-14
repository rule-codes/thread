import CPU
import Executor
import Stack_Atomic
#if !os(Windows)

    extension Thread.Executor.Completion {

        @safe
        final class Loop {

            let inbox: Executor.Job.Inbox
            var kernel: Kernel.Completion?
            let kernelWakeup: Kernel.Wakeup.Channel
            let shutdown: CPU.Atomic.Flag
            let exited: CPU.Atomic.Flag

            var queue: Executor.Job.Priority

            let maxCompletionsPerPoll: Int
            private let tick: (((Span<Kernel.Completion.Event>) -> Void) throws(Kernel.Completion.Error) -> Void) -> Outcome

            unowned var executor: Thread.Executor.Completion?

            init(
                kernel: consuming Kernel.Completion,
                maxCompletionsPerPoll: Int,
                tick: @escaping (((Span<Kernel.Completion.Event>) -> Void) throws(Kernel.Completion.Error) -> Void) -> Outcome
            ) {
                self.inbox = Executor.Job.Inbox()
                self.kernelWakeup = kernel.wakeup
                self.kernel = consume kernel
                self.shutdown = .init()
                self.exited = .init()
                self.queue = .init()
                self.maxCompletionsPerPoll = maxCompletionsPerPoll
                self.tick = tick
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

        func push(_ job: UnownedJob) -> Bool {
            switch inbox.push(Executor.Job.Link(job)) {
            case .added:
                return true

            case .wake:
                kernelWakeup.wake()
                return true

            case .closed:
                return false
            }
        }

        func end() {
            shutdown.set()
            kernelWakeup.wake()
        }

        func run() {
            Thread.Executor.Current.slot.value = self
            defer { Thread.Executor.Current.slot.value = nil }
            var eventBuffer: [Kernel.Completion.Event] = []
            eventBuffer.reserveCapacity(maxCompletionsPerPoll)

            while !shutdown.isSet {
                runJobs()
                if shutdown.isSet { break }

                guard let k = kernel.take() else {
                    preconditionFailure("Kernel completion storage is non-nil while the run loop is active")
                }
                eventBuffer.removeAll(keepingCapacity: true)
                let waitError: Kernel.Completion.Error?
                do throws(Kernel.Completion.Error) {
                    if inbox.park() {
                        _ = try k.wait { event in
                            eventBuffer.append(event)
                        }
                    } else {
                        _ = try k.flush()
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

                let outcome = tick { (body: (Span<Kernel.Completion.Event>) -> Void) throws(Kernel.Completion.Error) in
                    if let waitError { throw waitError }
                    body(eventBuffer.span)
                }
                if case .halt = outcome {
                    shutdown.set()
                    break
                }
            }

            repeat {
                runJobs()
            } while !inbox.close()
            exited.set()
        }

        private func runJobs() {
            while true {
                var jobs = inbox.take()
                while let link = jobs.next() {
                    queue.push(link.job)
                }
                guard let job = queue.pop() else { return }
                guard let executor else { return }
                unsafe job.runSynchronously(on: executor.asUnownedSerialExecutor())
            }
        }
    }

#endif
