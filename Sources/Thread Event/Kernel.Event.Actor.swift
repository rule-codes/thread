#if Event
    #if !os(Windows)
        @_spi(Syscall) import Kernel
        import Thread
        import Async_Channel
        import Memory

        extension Kernel.Event {

            public actor Actor {

                nonisolated private let polling: Thread.Executor.Polling

                var state: State = .running

                var registrations: [Kernel.Event.ID: Registration] = [:]

                private var isPollingShutdown = false

                public init(maxEventsPerPoll: Kernel.Event.Count = 256) throws(Kernel.Event.Failure) {
                    let source: Kernel.Event.Source
                    do throws(Kernel.Event.Driver.Error) {
                        source = try Kernel.Event.Source.platform()
                    } catch {
                        throw .right(Kernel.Event.Error(error))
                    }
                    let handle = Handle()
                    self.polling = Thread.Executor.Polling(
                        source: consume source,
                        maxEventsPerPoll: maxEventsPerPoll.underlying,
                        tick: { poll in .init(actorHandle: handle, poll: poll) }
                    )
                    handle.bind(self)
                }

                public init(
                    source: consuming Kernel.Event.Source,
                    maxEventsPerPoll: Kernel.Event.Count = 256
                ) {
                    let handle = Handle()
                    self.polling = Thread.Executor.Polling(
                        source: consume source,
                        maxEventsPerPoll: maxEventsPerPoll.underlying,
                        tick: { poll in .init(actorHandle: handle, poll: poll) }
                    )
                    handle.bind(self)
                }

                deinit {
                    if !isPollingShutdown {
                        isPollingShutdown = true
                        polling.shutdown()
                    }
                }
            }
        }

        extension Thread.Executor.Polling.Outcome {

            init(
                actorHandle: Kernel.Event.Actor.Handle,
                poll: ((Span<Kernel.Event>) -> Void) throws(Kernel.Event.Driver.Error) -> Void
            ) {
                guard let bound = actorHandle.actor else {
                    self = .continue
                    return
                }
                guard let actor = bound else {
                    self = .halt
                    return
                }

                do throws(Kernel.Event.Driver.Error) {
                    var outcome: Self = .continue
                    try poll { events in
                        // swift-linter:disable:next isolation assumption
                        // REASON: `tick` runs on the polling thread, which is this actor's executor.
                        outcome = actor.assumeIsolated { isolatedSelf in
                            guard isolatedSelf.state == .running else { return .halt }
                            isolatedSelf.dispatch(events)
                            return .continue
                        }
                    }
                    self = outcome
                } catch {
                    // swift-linter:disable:next isolation assumption
                    // REASON: `tick` runs on the polling thread, which is this actor's executor.
                    self = actor.assumeIsolated { isolatedSelf in
                        guard isolatedSelf.state == .running else { return .halt }
                        switch Kernel.Event.Actor.Recovery(for: error) {
                        case .retry:
                            return .continue

                        case .yieldAndRetry:
                            Kernel.Thread.yield()
                            return .continue

                        case .halt:
                            isolatedSelf.cleanup()
                            return .halt
                        }
                    }
                }
            }
        }

        extension Kernel.Event.Actor {

            nonisolated public var unownedExecutor: UnownedSerialExecutor {
                unsafe polling.asUnownedSerialExecutor()
            }

            nonisolated public var hops: Cardinal {
                polling.hops.capture()
            }
        }

        extension Kernel.Event.Actor {

            public static func shared() throws(Kernel.Event.Failure) -> Kernel.Event.Actor {
                try _shared.get()
            }

            private static let _shared: Result<Kernel.Event.Actor, Kernel.Event.Failure> = {
                do throws(Kernel.Event.Failure) {
                    return .success(try Kernel.Event.Actor())
                } catch {
                    return .failure(error)
                }
            }()
        }

        extension Kernel.Event.Actor {

            fileprivate func dispatch(_ events: Span<Kernel.Event>) {
                for index in events.indices {
                    let event = events[index]
                    guard var registration = registrations[event.id] else { continue }
                    registration.senders.drain(event: event, for: .read)
                    registration.senders.drain(event: event, for: .write)
                    registration.senders.drain(event: event, for: .priority)
                    if !Registration.Senders.changes.isEmpty {
                        registration.senders.drain(event: event, for: Registration.Senders.changes)
                    }
                    registrations[event.id] = registration
                }
            }

            fileprivate func cleanup() {
                guard state == .running else { return }
                state = .shuttingDown
                for (_, registration) in registrations {
                    registration.senders.closeAll()
                }
                registrations.removeAll()
            }

            public func shutdown() {
                cleanup()
                guard !isPollingShutdown else { return }
                isPollingShutdown = true
                polling.shutdown()
            }
        }

        extension Kernel.Event.Actor {

            public func register(
                _ fd: borrowing Kernel.Descriptor,
                interest: Kernel.Event.Interest = [.read, .write]
            ) throws(Kernel.Event.Failure) -> Kernel.Event.ID {

                guard state == .running else { throw .left(.shutdown) }

                let duped: Kernel.Descriptor
                do throws(Kernel.Descriptor.Duplicate.Error) {
                    duped = try Kernel.Descriptor.Duplicate.duplicate(fd)
                } catch {
                    switch error {
                    case .handle: throw .right(.invalidDescriptor)
                    case .tooManyOpen: throw .right(.platform(.EMFILE))
                    case .platform(let e): throw .right(.platform(e.code))
                    }
                }

                let id: Kernel.Event.ID
                do throws(Kernel.Event.Driver.Error) {
                    id = try polling.source.register(
                        descriptor: consume duped,
                        interest: interest
                    )
                } catch {
                    throw .right(Kernel.Event.Error(error))
                }

                registrations[id] = Registration()
                return id
            }

            private func arm(
                id: Kernel.Event.ID,
                interest: Kernel.Event.Interest
            ) throws(Kernel.Event.Driver.Error) {
                try polling.source.arm(id: id, interest: interest)
            }

            private func remove(
                _ sender: Async.Channel<Kernel.Event>.Unbounded.Sender,
                from registrationID: Kernel.Event.ID,
                interest: Kernel.Event.Interest
            ) {
                guard var registration = registrations[registrationID] else { return }
                registration.senders.remove(sender, for: interest)
                registrations[registrationID] = registration
            }

            public func wait(
                for registrationID: Kernel.Event.ID,
                interest: Kernel.Event.Interest
            ) async throws(Kernel.Event.Failure) {

                guard state == .running else { throw .left(.shutdown) }
                let channel = Async.Channel<Kernel.Event>.Unbounded()
                let sender = channel.sender
                registrations[registrationID]?.senders.append(sender, for: interest)

                do throws(Kernel.Event.Driver.Error) {
                    try arm(id: registrationID, interest: interest)
                } catch {
                    remove(sender, from: registrationID, interest: interest)
                    throw Kernel.Event.Failure.right(Kernel.Event.Error(error))
                }

                let ends = (consume channel).take().ends()
                let received: Kernel.Event?
                do {
                    received = try await ends.receiver.receive()
                } catch {
                    remove(sender, from: registrationID, interest: interest)
                    throw Kernel.Event.Failure.left(.cancelled)
                }

                guard received != nil else {
                    throw state == .running
                        ? Kernel.Event.Failure.right(.deregistered) : Kernel.Event.Failure.left(.shutdown)
                }
            }

            public func wait(
                on fd: borrowing Kernel.Descriptor,
                interest: Kernel.Event.Interest
            ) async throws(Kernel.Event.Failure) {
                let registrationID = try register(fd, interest: interest)
                defer { deregister(registrationID) }
                try await wait(for: registrationID, interest: interest)
            }

            public func deregister(_ registrationID: Kernel.Event.ID) {
                guard let registration = registrations.removeValue(forKey: registrationID) else {
                    return
                }
                registration.senders.closeAll()
                do throws(Kernel.Event.Driver.Error) {
                    try polling.source.deregister(id: registrationID)
                } catch {

                }
            }
        }

        #if os(macOS) || os(iOS) || os(tvOS) || os(watchOS) || os(visionOS) || os(Linux)
            extension Kernel.Event.Actor {

                public func wait(exit pid: ISO.`9945`.Kernel.Process.ID) async throws(Kernel.Event.Failure) {
                    let process: POSIX.Kernel.Process.Descriptor
                    do throws(POSIX.Kernel.Process.Descriptor.Error) {
                        process = try POSIX.Kernel.Process.Descriptor.create(pid: pid)
                    } catch {
                        switch error {
                        case .create(let code): throw .right(.platform(code))
                        case .interrupted: throw .left(.cancelled)
                        }
                    }
                    let descriptor = Kernel.Descriptor(consume process)
                    try await wait(on: descriptor, interest: .read)
                }
            }
        #endif
    #endif
#endif
