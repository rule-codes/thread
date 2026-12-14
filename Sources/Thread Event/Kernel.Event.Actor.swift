#if Event
    #if !os(Windows)
        @_spi(Syscall) import Kernel
        public import Thread
        import Async_Channel
        import Memory
        import Thread_Lease

        extension Kernel.Event {

            public actor Actor {

                nonisolated private let polling: Thread.Executor.Polling

                let state: State

                private var isPollingShutdown = false

                public init(maxEventsPerPoll: Kernel.Event.Count = 256) throws(Kernel.Event.Failure) {
                    let source: Kernel.Event.Source
                    do throws(Kernel.Event.Driver.Error) {
                        source = try Kernel.Event.Source.platform()
                    } catch {
                        throw .right(Kernel.Event.Error(error))
                    }
                    self.init(source: consume source, maxEventsPerPoll: maxEventsPerPoll)
                }

                public init(
                    source: consuming Kernel.Event.Source,
                    maxEventsPerPoll: Kernel.Event.Count = 256
                ) {
                    let state = State()
                    self.state = state
                    self.polling = Thread.Executor.Polling(
                        source: consume source,
                        maxEventsPerPoll: maxEventsPerPoll.underlying,
                        tick: { poll in .init(state: state, poll: poll) }
                    )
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
                state: Kernel.Event.Actor.State,
                poll: ((Span<Kernel.Event>) -> Void) throws(Kernel.Event.Driver.Error) -> Void
            ) {
                guard state.phase == .running else {
                    self = .halt
                    return
                }
                do throws(Kernel.Event.Driver.Error) {
                    try poll { events in state.dispatch(events) }
                    self = .continue
                } catch {
                    switch Kernel.Event.Actor.Recovery(for: error) {
                    case .retry:
                        self = .continue

                    case .yieldAndRetry:
                        Kernel.Thread.yield()
                        self = .continue

                    case .halt:
                        state.cleanup()
                        self = .halt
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

            nonisolated public var executor: Thread.Executor.Polling {
                polling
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

            var phase: State.Phase { state.phase }

            var registrations: [Kernel.Event.ID: Pending] { state.registrations }

            public func shutdown() async {
                if let reserve = state.reserve {
                    state.reserve = nil
                    await reserve.shutdown()
                }
                state.cleanup()
                guard !isPollingShutdown else { return }
                isPollingShutdown = true
                polling.shutdown()
            }
        }

        extension Kernel.Event.Actor {

            public func pool(count: Memory.Pool.Count, size: Memory.Address.Count) {
                state.reserve = Kernel.Lease.Reserve(count: count, size: size)
            }

            public func lease(
                minimum: Memory.Address.Count
            ) async throws(Kernel.Lease.Error) -> Kernel.Lease {
                guard let reserve = state.reserve else { throw .absent }
                return try await reserve.lease(minimum: minimum)
            }
        }

        extension Kernel.Event.Actor {

            public func register(
                _ fd: borrowing Kernel.Descriptor,
                interest: Kernel.Event.Interest = [.read, .write]
            ) throws(Kernel.Event.Failure) -> Kernel.Event.ID {

                guard state.phase == .running else { throw .left(.shutdown) }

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

                state.registrations[id] = Pending()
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
                guard var registration = state.registrations[registrationID] else { return }
                registration.senders.remove(sender, for: interest)
                state.registrations[registrationID] = registration
            }

            public func wait(
                for registrationID: Kernel.Event.ID,
                interest: Kernel.Event.Interest
            ) async throws(Kernel.Event.Failure) {

                guard state.phase == .running else { throw .left(.shutdown) }
                let channel = Async.Channel<Kernel.Event>.Unbounded()
                let sender = channel.sender
                state.registrations[registrationID]?.senders.append(sender, for: interest)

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
                    throw state.phase == .running
                        ? Kernel.Event.Failure.right(.deregistered) : Kernel.Event.Failure.left(.shutdown)
                }
            }

            public func wait(
                on fd: borrowing Kernel.Descriptor,
                interest: Kernel.Event.Interest
            ) async throws(Kernel.Event.Failure) {
                guard Edge.Direction(interest) != nil else {
                    let registrationID = try register(fd, interest: interest)
                    defer { deregister(registrationID) }
                    try await wait(for: registrationID, interest: interest)
                    return
                }
                let registration = try register(lent: fd)
                let result: Result<Void, Kernel.Event.Failure>
                do throws(Kernel.Event.Failure) {
                    try await wait(registration, for: interest)
                    result = .success(())
                } catch {
                    result = .failure(error)
                }
                deregister(registration, lent: fd)
                try result.get()
            }

            public func deregister(_ registrationID: Kernel.Event.ID) {
                guard let registration = state.registrations.removeValue(forKey: registrationID) else {
                    return
                }
                registration.senders.closeAll()
                do throws(Kernel.Event.Driver.Error) {
                    try polling.source.deregister(id: registrationID)
                } catch {

                }
            }
        }

        extension Kernel.Event.Actor {

            public func register(
                lent fd: borrowing Kernel.Descriptor
            ) throws(Kernel.Event.Failure) -> Registration {
                guard state.phase == .running else { throw .left(.shutdown) }
                let id: Kernel.Event.ID
                do throws(Kernel.Event.Driver.Error) {
                    id = try polling.source.register(lent: fd, interest: [.read, .write])
                } catch {
                    throw .right(Kernel.Event.Error(error))
                }
                state.edges[id] = Edge()
                return Registration(id: id)
            }

            public func wait(
                _ registration: borrowing Registration,
                for interest: Kernel.Event.Interest
            ) async throws(Kernel.Event.Failure) {
                guard state.phase == .running else { throw .left(.shutdown) }
                guard let direction = Edge.Direction(interest) else {
                    throw .right(.platform(.EINVAL))
                }
                let id = registration.id
                guard let slot = state.edges[id]?[direction] else { throw .right(.notRegistered) }
                if slot.latched {
                    _ = state.modify(id) { $0[direction].latched = false }
                    return
                }
                guard !slot.isWaiting else { throw .right(.alreadyRegistered) }
                guard !Task.isCancelled else { throw .left(.cancelled) }

                state.tokens &+= 1
                let token = state.tokens
                let state = self.state
                let outcome = await withTaskCancellationHandler {
                    await unsafe withUnsafeContinuation { (waiter: UnsafeContinuation<Edge.Outcome, Never>) in
                        _ = state.modify(id) { edge in
                            unsafe edge[direction].waiter = waiter
                            edge[direction].token = token
                        }
                    }
                } onCancel: {
                    Task { await self.cancel(id, direction, token: token) }
                }

                switch outcome {
                case .ready:
                    return

                case .cancelled:
                    throw .left(.cancelled)

                case .ended:
                    throw state.phase == .running ? .right(.deregistered) : .left(.shutdown)
                }
            }

            public func deregister(
                _ registration: consuming Registration,
                lent fd: borrowing Kernel.Descriptor
            ) {
                let id = registration.id
                guard let edge = state.edges.removeValue(forKey: id) else { return }
                edge.end()
                do throws(Kernel.Event.Driver.Error) {
                    try polling.source.deregister(id: id, lent: fd)
                } catch {

                }
            }

            private func cancel(_ id: Kernel.Event.ID, _ direction: Edge.Direction, token: UInt64) {
                _ = state.modify(id) { $0[direction].cancel(token: token) }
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
                    guard state.phase == .running else { throw .left(.shutdown) }
                    let registrationID: Kernel.Event.ID
                    do throws(Kernel.Event.Driver.Error) {
                        registrationID = try polling.source.register(
                            descriptor: Kernel.Descriptor(consume process),
                            interest: .read
                        )
                    } catch {
                        throw .right(Kernel.Event.Error(error))
                    }
                    state.registrations[registrationID] = Pending()
                    defer { deregister(registrationID) }
                    try await wait(for: registrationID, interest: .read)
                }
            }
        #endif
    #endif
#endif
