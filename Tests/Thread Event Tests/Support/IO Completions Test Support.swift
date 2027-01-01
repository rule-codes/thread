#if Event && Completion
    import Kernel_Event
    import Buffer
    import Kernel
    import Memory
    import Synchronization
    import Thread
    #if !os(Windows)

        @_spi(Syscall) import Kernel_Completion
        import Thread_Event
        import Thread_Completion
        #if os(Linux)
            import Linux_Kernel
        #endif

        extension IO where Capabilities == Basic.Capabilities {

            static func preferred() throws(Basic.Error) -> IO<Basic.Capabilities> {
                #if os(Linux)
                    if Kernel.IO.Uring.isSupported {
                        do throws(Kernel.Completion.Error) {
                            return try Self.completions()
                        } catch {
                            throw Basic.Error(Kernel.Completion.Failure.kernel(error))
                        }
                    }
                #endif
                do throws(Kernel.Event.Failure) {
                    return try Self.events()
                } catch {
                    throw Basic.Error(error)
                }
            }
        }

        extension Kernel.Completion {

            final class Fake: Sendable {
                // SAFETY: the test and the driver thread read and write one synchronous state; a driver closure cannot await an actor.
                private let state = Mutex(State())
                private let running = Thread.Gate()
                private let ended = Thread.Gate()
                let recorded = Kernel.Event.Fake.Changes()

                init(held: Bool = false) {
                    if !held {
                        running.open()
                    }
                }
            }
        }

        extension Kernel.Completion.Fake {

            struct State {
                var submissions: [Kernel.Completion.Submission] = []
                var completions: [Kernel.Completion.Event] = []
                var flushes = 0
                var reply: (@Sendable (Kernel.Completion.Submission) -> Kernel.Completion.Event?)? = nil
                var response: (@Sendable (Kernel.Completion.Submission) -> [Kernel.Completion.Event])? = nil
                var submitFailure: Kernel.Completion.Error? = nil
            }

            func start() {
                running.open()
            }

            var reply: (@Sendable (Kernel.Completion.Submission) -> Kernel.Completion.Event?)?
            {
                get { state.withLock { $0.reply } }
                set { state.withLock { $0.reply = newValue } }
            }

            var response: (@Sendable (Kernel.Completion.Submission) -> [Kernel.Completion.Event])?
            {
                get { state.withLock { $0.response } }
                set { state.withLock { $0.response = newValue } }
            }

            package func reject(with error: Kernel.Completion.Error) {
                state.withLock { $0.submitFailure = error }
            }

            var submissions: [Kernel.Completion.Submission] {
                state.withLock { $0.submissions }
            }

            var flushes: Int {
                state.withLock { $0.flushes }
            }

            var isClosed: Bool {
                ended.isOpen
            }

            func closed(
                timeout: Swift.Duration = .seconds(5)
            ) -> Bool {
                ended.wait(timeout: timeout)
            }

            func recordSubmission(
                _ submission: Kernel.Completion.Submission
            ) throws(Kernel.Completion.Error) {
                let failure: Kernel.Completion.Error? = state.withLock { state in
                    if let failure = state.submitFailure {
                        state.submitFailure = nil
                        return failure
                    }
                    state.submissions.append(submission)
                    if let respond = state.response {
                        state.completions.append(contentsOf: respond(submission))
                    } else if let respond = state.reply, let event = respond(submission) {
                        state.completions.append(event)
                    }
                    return nil
                }
                recorded.changed()
                if let failure {
                    throw failure
                }
            }

            func drainCompletions(
                _ visit: (Kernel.Completion.Event) -> Void
            ) -> Kernel.Completion.Event.Count {
                running.wait()
                let events = state.withLock { state in
                    let events = state.completions
                    state.completions.removeAll()
                    return events
                }

                var count: Kernel.Completion.Event.Count = .zero
                for event in events {
                    visit(event)
                    count = count.add.saturating(.one)
                }
                return count
            }

            func recordFlush() -> Kernel.Completion.Submission.Count {
                state.withLock { $0.flushes += 1 }
                return .zero
            }

            func recordClose() {
                ended.open()
                running.open()
            }

            func recordWakeup() {}
        }

        extension Kernel.Completion {

            static func fake(_ backend: Fake) -> Self {
                let driver = Self.Driver(
                    submit: { submission, _ throws(Kernel.Completion.Error) in
                        try backend.recordSubmission(submission)
                    },
                    flush: {
                        backend.recordFlush()
                    },
                    drain: { visit in
                        backend.drainCompletions(visit)
                    },
                    wait: { _, visit in
                        _ = backend.recordFlush()
                        return backend.drainCompletions(visit) == .zero ? [] : .completions
                    },
                    close: {
                        backend.recordClose()
                    }
                )
                let wakeup = Kernel.Wakeup.Channel(signal: { backend.recordWakeup() })
                return Kernel.Completion(
                    driver: consume driver,
                    wakeup: wakeup,
                    notification: nil,
                    capabilities: .init()
                )
            }
        }

        extension Kernel.Completion.Actor {

            static func fake(
                maxCompletionsPerPoll: Kernel.Completion.Event.Count = 256
            ) -> (Kernel.Completion.Actor, Kernel.Completion.Fake) {
                let backend = Kernel.Completion.Fake(held: true)
                let actor = Kernel.Completion.Actor(
                    kernel: Kernel.Completion.fake(backend),
                    maxCompletionsPerPoll: maxCompletionsPerPoll
                )
                backend.start()
                return (actor, backend)
            }
        }

    #endif
#endif
