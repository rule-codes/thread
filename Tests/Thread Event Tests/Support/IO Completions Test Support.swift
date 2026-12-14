#if Event && Completion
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
                    if Linux.Kernel.IO.Uring.isSupported {
                        do throws(POSIX.Kernel.Completion.Error) {
                            return try Self.completions()
                        } catch {
                            throw Basic.Error(POSIX.Kernel.Completion.Failure.kernel(error))
                        }
                    }
                #endif
                do throws(POSIX.Kernel.Event.Failure) {
                    return try Self.events()
                } catch {
                    throw Basic.Error(error)
                }
            }
        }

        extension POSIX.Kernel.Completion {

            final class Fake: @unchecked Sendable {

                private let sync: Synchronizer.Blocking<1> = .init()

                private var _submissions: [POSIX.Kernel.Completion.Submission] = []
                private var _completions: [POSIX.Kernel.Completion.Event] = []
                private var _flushes: Int = 0
                private var _isClosed: Bool = false
                private var _reply: (@Sendable (POSIX.Kernel.Completion.Submission) -> POSIX.Kernel.Completion.Event?)? = nil
                private var _response: (@Sendable (POSIX.Kernel.Completion.Submission) -> [POSIX.Kernel.Completion.Event])? = nil
                private var _started: Bool = true
                private var _submitFailure: POSIX.Kernel.Completion.Error? = nil

                init() {}
            }
        }

        extension POSIX.Kernel.Completion.Fake {

            func hold() {
                sync.synchronize { _started = false }
            }

            func start() {
                sync.synchronize { _started = true }
                sync.broadcast()
            }

            var reply: (@Sendable (POSIX.Kernel.Completion.Submission) -> POSIX.Kernel.Completion.Event?)?
            {
                get { sync.synchronize { _reply } }
                set { sync.synchronize { _reply = newValue } }
            }

            var response: (@Sendable (POSIX.Kernel.Completion.Submission) -> [POSIX.Kernel.Completion.Event])?
            {
                get { sync.synchronize { _response } }
                set { sync.synchronize { _response = newValue } }
            }

            package func reject(with error: POSIX.Kernel.Completion.Error) {
                sync.synchronize { _submitFailure = error }
            }

            var submissions: [POSIX.Kernel.Completion.Submission] {
                sync.synchronize { _submissions }
            }

            var flushes: Int {
                sync.synchronize { _flushes }
            }

            var isClosed: Bool {
                sync.synchronize { _isClosed }
            }

            func wait(
                for count: POSIX.Kernel.Completion.Submission.Count,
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
                _ submission: POSIX.Kernel.Completion.Submission
            ) throws(POSIX.Kernel.Completion.Error) {
                let failure: POSIX.Kernel.Completion.Error? = sync.synchronize {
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
                _ visit: (POSIX.Kernel.Completion.Event) -> Void
            ) -> POSIX.Kernel.Completion.Event.Count {
                sync.lock()
                while !_started && !_isClosed {
                    sync.wait(condition: Ordinal(UInt(0)))
                }
                let events = _completions
                _completions.removeAll()
                sync.unlock()

                var count: POSIX.Kernel.Completion.Event.Count = .zero
                for event in events {
                    visit(event)
                    count += .one
                }
                return count
            }

            func recordFlush() -> POSIX.Kernel.Completion.Submission.Count {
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

        extension POSIX.Kernel.Completion {

            static func fake(_ backend: Fake) -> Self {
                let driver = Self.Driver(
                    submit: { submission, _ throws(POSIX.Kernel.Completion.Error) in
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
                let wakeup = POSIX.Kernel.Wakeup.Channel(signal: { backend.recordWakeup() })
                return POSIX.Kernel.Completion(
                    driver: consume driver,
                    wakeup: wakeup,
                    notification: nil,
                    capabilities: .init()
                )
            }
        }

        extension POSIX.Kernel.Completion.Actor {

            static func fake(
                maxCompletionsPerPoll: POSIX.Kernel.Completion.Event.Count = 256
            ) -> (POSIX.Kernel.Completion.Actor, POSIX.Kernel.Completion.Fake) {
                let backend = POSIX.Kernel.Completion.Fake()
                backend.hold()
                let actor = POSIX.Kernel.Completion.Actor(
                    kernel: POSIX.Kernel.Completion.fake(backend),
                    maxCompletionsPerPoll: maxCompletionsPerPoll
                )
                backend.start()
                return (actor, backend)
            }
        }

    #endif
#endif
