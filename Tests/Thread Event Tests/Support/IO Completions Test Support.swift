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
        import Synchronizer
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

            final class Fake: @unchecked Sendable {

                // SAFETY: `drainCompletions` parks the driver thread until a completion arrives, and a `Mutex` cannot wait.
                private let sync: Synchronizer.Blocking<1> = .init()

                private var _submissions: [Kernel.Completion.Submission] = []
                private var _completions: [Kernel.Completion.Event] = []
                private var _flushes: Int = 0
                private var _isClosed: Bool = false
                private var _reply: (@Sendable (Kernel.Completion.Submission) -> Kernel.Completion.Event?)? = nil
                private var _response: (@Sendable (Kernel.Completion.Submission) -> [Kernel.Completion.Event])? = nil
                private var _started: Bool = true
                private var _submitFailure: Kernel.Completion.Error? = nil

                init() {}
            }
        }

        extension Kernel.Completion.Fake {

            func hold() {
                sync.synchronize { _started = false }
            }

            func start() {
                sync.synchronize { _started = true }
                sync.broadcast()
            }

            var reply: (@Sendable (Kernel.Completion.Submission) -> Kernel.Completion.Event?)?
            {
                get { sync.synchronize { _reply } }
                set { sync.synchronize { _reply = newValue } }
            }

            var response: (@Sendable (Kernel.Completion.Submission) -> [Kernel.Completion.Event])?
            {
                get { sync.synchronize { _response } }
                set { sync.synchronize { _response = newValue } }
            }

            package func reject(with error: Kernel.Completion.Error) {
                sync.synchronize { _submitFailure = error }
            }

            var submissions: [Kernel.Completion.Submission] {
                sync.synchronize { _submissions }
            }

            var flushes: Int {
                sync.synchronize { _flushes }
            }

            var isClosed: Bool {
                sync.synchronize { _isClosed }
            }

            func wait(
                for count: Kernel.Completion.Submission.Count,
                timeout: Swift.Duration = .seconds(5)
            ) -> Bool {
                let deadline = ContinuousClock.now.advanced(by: timeout)
                sync.lock()
                defer { sync.unlock() }
                while _submissions.count < Int(clamping: count) {
                    let remaining = ContinuousClock.now.duration(to: deadline)
                    guard remaining > .zero else { return false }
                    _ = sync.wait(condition: 0, timeout: remaining)
                }
                return true
            }

            func closed(
                timeout: Swift.Duration = .seconds(5)
            ) -> Bool {
                let deadline = ContinuousClock.now.advanced(by: timeout)
                sync.lock()
                defer { sync.unlock() }
                while !_isClosed {
                    let remaining = ContinuousClock.now.duration(to: deadline)
                    guard remaining > .zero else { return false }
                    _ = sync.wait(condition: 0, timeout: remaining)
                }
                return true
            }

            func recordSubmission(
                _ submission: Kernel.Completion.Submission
            ) throws(Kernel.Completion.Error) {
                let failure: Kernel.Completion.Error? = sync.synchronize {
                    if let failure = _submitFailure {
                        _submitFailure = nil
                        return failure
                    }
                    _submissions.append(submission)
                    if let respond = _response {
                        _completions.append(contentsOf: respond(submission))
                    } else if let respond = _reply, let event = respond(submission) {
                        _completions.append(event)
                    }
                    return nil
                }
                sync.broadcast()
                if let failure {
                    throw failure
                }
            }

            func drainCompletions(
                _ visit: (Kernel.Completion.Event) -> Void
            ) -> Kernel.Completion.Event.Count {
                sync.lock()
                while !_started && !_isClosed {
                    sync.wait(condition: Ordinal(UInt(0)))
                }
                let events = _completions
                _completions.removeAll()
                sync.unlock()

                var count: Kernel.Completion.Event.Count = .zero
                for event in events {
                    visit(event)
                    count += .one
                }
                return count
            }

            func recordFlush() -> Kernel.Completion.Submission.Count {
                sync.synchronize { _flushes += 1 }
                return .zero
            }

            func recordClose() {
                sync.synchronize {
                    _isClosed = true
                }
                sync.broadcast()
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
                let backend = Kernel.Completion.Fake()
                backend.hold()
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
