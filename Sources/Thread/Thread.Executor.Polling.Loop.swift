import Index
import Queue
#if !os(Windows)

    extension Thread.Executor.Polling {

        @safe
        final class Loop {

            var jobs: Queue::Queue<UnownedJob>
            var drainBuffer: Queue::Queue<UnownedJob>
            let queueLock: Kernel.Thread.Mutex
            var waitSource: Thread.Executor.Wait.Event.Source
            let shutdown: Executor::Executor.Shutdown.Flag

            var exited: Bool
            let maxEventsPerPoll: Int
            let priorityTracking: Bool
            let tick:
                (
                    () throws(Kernel.Event.Driver.Error) -> UnsafeBufferPointer<Kernel.Event>
                ) -> Outcome

            unowned var executor: Thread.Executor.Polling?

            init(
                source: consuming Kernel.Event.Source,
                maxEventsPerPoll: Int,
                priorityTracking: Bool,
                tick:
                    @escaping (
                        () throws(Kernel.Event.Driver.Error) -> UnsafeBufferPointer<Kernel.Event>
                    ) -> Outcome
            ) {
                self.jobs = .init(minimumCapacity: Index<UnownedJob>.Count(64))
                self.drainBuffer = .init(minimumCapacity: Index<UnownedJob>.Count(64))
                self.queueLock = .init()
                self.waitSource = .init(source: consume source)
                self.shutdown = .init()
                self.exited = false
                self.maxEventsPerPoll = maxEventsPerPoll
                self.priorityTracking = priorityTracking
                unsafe self.tick = tick
                self.executor = nil
            }
        }
    }

    extension Thread.Executor.Polling.Loop {

        func end() {
            shutdown.set()
            waitSource.wakeup.wake()
        }

        func run() {
            var eventBuffer = [Kernel.Event](repeating: Kernel.Event.empty, count: maxEventsPerPoll)
            while !shutdown.isSet {
                drainJobs()
                if shutdown.isSet { break }

                let count: Cardinal
                let waitError: Kernel.Event.Driver.Error?
                do throws(Kernel.Event.Driver.Error) {
                    count = try waitSource.wait(deadline: nil, into: &eventBuffer)
                    waitError = nil
                } catch {
                    count = .zero
                    waitError = error
                }
                if shutdown.isSet { break }

                let outcome = eventBuffer.withUnsafeBufferPointer { base in
                    unsafe tick {
                        () throws(Kernel.Event.Driver.Error) -> UnsafeBufferPointer<Kernel.Event> in
                        if let waitError { throw waitError }
                        return unsafe UnsafeBufferPointer<Kernel.Event>(
                            start: base.baseAddress,
                            count: Int(clamping: count)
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
                    executor.run(job)
                }
            }
        }
    }

#endif
