#if !os(Windows)

    import CPU
    import Executor
    import Kernel_Event
    import Kernel_Thread
    import Stack_Atomic
    import Synchronization
    import Synchronizer

    extension Thread.Executor.Polling.Loop {

        final class Owner {
            let loop: Thread.Executor.Polling.Loop

            private unowned let executor: Thread.Executor.Polling
            private let maxEventsPerPoll: Cardinal
            private let tick: (((Span<Kernel.Event>) -> Void) throws(Kernel.Event.Driver.Error) -> Void) -> Thread.Executor.Polling.Outcome
            var ready: Thread.Executor.Ready

            init(
                loop: Thread.Executor.Polling.Loop,
                executor: Thread.Executor.Polling,
                maxEventsPerPoll: Cardinal,
                tick: @escaping (((Span<Kernel.Event>) -> Void) throws(Kernel.Event.Driver.Error) -> Void) -> Thread.Executor.Polling.Outcome
            ) {
                self.loop = loop
                self.executor = executor
                self.maxEventsPerPoll = maxEventsPerPoll
                self.tick = tick
                self.ready = .init(count: loop.count)
            }
        }
    }

    extension Thread.Executor.Polling.Loop.Owner {

        static let slot: Kernel.Thread.Local<Thread.Executor.Polling.Loop.Owner> = Thread.Executor.Current.local()

        func run() {
            Thread.Executor.Current.slot.value = loop
            Self.slot.value = self
            defer {
                Self.slot.value = nil
                Thread.Executor.Current.slot.value = nil
            }
            var buffer = [Kernel.Event](repeating: Kernel.Event.empty, count: Int(clamping: min(maxEventsPerPoll, Thread.Executor.Ready.most)))
            var alarm = loop.source.withLock { Thread.Executor.Polling.Alarm(source: $0.source) }
            defer { loop.source.withLock { alarm.remove(from: $0.source) } }
            while !loop.shutdown.isSet {
                runJobs()
                if loop.shutdown.isSet { break }

                var count: Cardinal
                let failure: Kernel.Event.Driver.Error?
                do throws(Kernel.Event.Driver.Error) {
                    count = try poll(into: &buffer, alarm: &alarm)
                    failure = nil
                } catch {
                    count = .zero
                    failure = error
                }
                if loop.shutdown.isSet { break }
                count = alarm.remove(from: &buffer, count: count)

                let outcome = tick { (body: (Span<Kernel.Event>) -> Void) throws(Kernel.Event.Driver.Error) in
                    if let failure { throw failure }
                    body(buffer.span.extracting(first: Int(clamping: count)))
                }
                switch outcome {
                case .continue:
                    continue

                case .rest:
                    rest()

                case .halt:
                    loop.shutdown.set()
                }
            }

            repeat {
                ready.flush()
                runJobs()
            } while !ready.schedules.isEmpty || !loop.timed.close() || !loop.inbox.close()
            loop.exited.set()
        }

        private func poll(
            into buffer: inout [Kernel.Event],
            alarm: inout Thread.Executor.Polling.Alarm
        ) throws(Kernel.Event.Driver.Error) -> Cardinal {
            let isIdle = loop.inbox.park() && loop.timed.park()
            return try loop.source.withLock { source throws(Kernel.Event.Driver.Error) in
                let deadline: Clock.Continuous.Deadline? =
                    isIdle ? alarm.deadline(for: ready.schedules, on: source.source) : .at(Clock.Continuous.now)
                return try source.wait(deadline: deadline, into: &buffer)
            }
        }

        private func rest() {
            while !loop.shutdown.isSet {
                runJobs()
                let deadline = ready.schedules.wake
                loop.idle.synchronize {
                    while !loop.shutdown.isSet && loop.inbox.park() && loop.timed.park() {
                        guard loop.idle.wait(condition: 0, until: deadline) else { return }
                    }
                }
            }
        }

        private func runJobs() {
            while let job = ready.next(loop.inbox, loop.timed) {
                executor.run(job)
            }
        }
    }

#endif
