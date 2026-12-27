#if Event
    #if !os(Windows)
        public import Kernel_Event
        @_spi(Syscall) import Kernel
        public import Thread
        import Async_Channel
        import Memory
        import Ownership
        import Synchronization
        import Thread_Lease

        extension Kernel.Event {

            public actor Actor {

                nonisolated let polling: Thread.Executor.Polling

                let state: State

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
                    state.loop = polling.loop
                }

                deinit {
                    state.reserve?.close()
                    polling.shutdown()
                }
            }
        }

        extension Thread.Executor.Polling.Outcome {

            init(
                state: Kernel.Event.Actor.State,
                poll: ((Span<Kernel.Event>) -> Void) throws(Kernel.Event.Driver.Error) -> Void
            ) {
                guard state.phase == .running else {
                    self = .rest
                    return
                }
                state.cancel()
                state.receive()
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
                        self = .rest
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

            @_spi(Testing)
            public func deliver(_ events: Span<Kernel.Event>) {
                state.dispatch(events)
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
                state.reserve?.close()
                state.reserve = nil
                state.cleanup()
            }
        }

        extension Kernel.Event.Actor {

            public func pool(count: Memory.Pool.Count, size: Memory.Address.Count) {
                state.reserve?.close()
                state.reserve = Kernel.Lease.Reserve(count: count, size: size)
            }

            public func lease(
                minimum: Memory.Address.Count
            ) async throws(Kernel.Lease.Error) -> Kernel.Lease {
                guard state.phase == .running else { throw .shutdown }
                guard let reserve = state.reserve else { throw .absent }
                return try await reserve.lease(minimum: minimum)
            }
        }

        extension Kernel.Event.Actor {

            func register(
                _ descriptor: consuming Kernel.Descriptor,
                interest: Kernel.Event.Interest
            ) throws(Kernel.Event.Failure) -> Kernel.Event.ID {

                guard state.phase == .running else { throw .left(.shutdown) }

                let id: Kernel.Event.ID
                do throws(Kernel.Event.Driver.Error) {
                    id = try polling.loop.waitSource.source.register(descriptor: consume descriptor, interest: interest)
                } catch {
                    throw .right(Kernel.Event.Error(error))
                }

                state.registrations[id] = Pending()
                return id
            }

            func register(
                lent fd: borrowing Kernel.Descriptor,
                interest: Kernel.Event.Interest
            ) throws(Kernel.Event.Failure) -> Kernel.Event.ID {

                guard state.phase == .running else { throw .left(.shutdown) }

                let id: Kernel.Event.ID
                do throws(Kernel.Event.Driver.Error) {
                    id = try polling.loop.waitSource.source.register(lent: fd, interest: interest)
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
                try polling.loop.waitSource.source.arm(id: id, interest: interest)
            }

            private func remove(
                _ sender: Ownership.Slot<Pending.Senders.Sender>,
                from registrationID: Kernel.Event.ID,
                interest: Kernel.Event.Interest
            ) {
                guard var registration = state.registrations[registrationID] else { return }
                registration.senders.remove(sender, for: interest)
                state.registrations[registrationID] = registration
            }

            func wait(
                for registrationID: Kernel.Event.ID,
                interest: Kernel.Event.Interest
            ) async throws(Kernel.Event.Failure) {

                guard state.phase == .running else { throw .left(.shutdown) }
                if let latched = state.registrations[registrationID]?.latched, !latched.isDisjoint(with: interest) {
                    state.modify(pending: registrationID) { $0.latched.subtract(interest) }
                    return
                }
                let ends = Async.Channel<Kernel.Event, Never>.ends(capacity: 1)
                let sender = Ownership.Slot(ends.sender)
                var receiver = ends.receiver
                state.modify(pending: registrationID) { $0.senders.append(sender, for: interest) }

                do throws(Kernel.Event.Driver.Error) {
                    try arm(id: registrationID, interest: interest)
                } catch {
                    remove(sender, from: registrationID, interest: interest)
                    throw Kernel.Event.Failure.right(Kernel.Event.Error(error))
                }

                let received: Kernel.Event?
                do throws(Async.Channel<Kernel.Event, Never>.Interruption) {
                    received = try await receiver.next()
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
                    let registrationID = try register(lent: fd, interest: interest)
                    let result: Result<Void, Kernel.Event.Failure>
                    do throws(Kernel.Event.Failure) {
                        try await wait(for: registrationID, interest: interest)
                        result = .success(())
                    } catch {
                        result = .failure(error)
                    }
                    deregister(registrationID, lent: fd)
                    try result.get()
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

            func deregister(_ registrationID: Kernel.Event.ID) {
                guard let registration = state.registrations.removeValue(forKey: registrationID) else {
                    return
                }
                registration.senders.closeAll()
                do throws(Kernel.Event.Driver.Error) {
                    try polling.loop.waitSource.source.deregister(id: registrationID)
                } catch {

                }
            }

            func deregister(_ registrationID: Kernel.Event.ID, lent fd: borrowing Kernel.Descriptor) {
                guard let registration = state.registrations.removeValue(forKey: registrationID) else {
                    return
                }
                registration.senders.closeAll()
                do throws(Kernel.Event.Driver.Error) {
                    try polling.loop.waitSource.source.deregister(id: registrationID, lent: fd)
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
                    id = try polling.loop.waitSource.source.register(lent: fd, interest: [.read, .write])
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
                    state.cancellations.withLock { $0.append(Edge.Cancellation(id: id, direction: direction, token: token)) }
                    self.polling.wake()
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
                    try polling.loop.waitSource.source.deregister(id: id, lent: fd)
                } catch {

                }
            }
        }

        #if os(macOS) || os(iOS) || os(tvOS) || os(watchOS) || os(visionOS) || os(Linux)
            extension Kernel.Event.Actor {

                public func wait(exit pid: ISO.`9945`.Kernel.Process.ID) async throws(Kernel.Event.Failure) {
                    let process: Kernel.Process.Descriptor
                    do throws(Kernel.Process.Descriptor.Error) {
                        process = try Kernel.Process.Descriptor.create(pid: pid)
                    } catch {
                        switch error {
                        case .create(let code): throw .right(.platform(code))
                        case .interrupted: throw .left(.cancelled)
                        }
                    }
                    #if os(Linux)
                        try await wait(exit: Kernel.Descriptor(consume process))
                    #else
                        let registrationID = try register(Kernel.Descriptor(consume process), interest: .read)
                        defer { deregister(registrationID) }
                        try await wait(for: registrationID, interest: .read)
                    #endif
                }
            }
        #endif

        #if os(Linux)
            extension Kernel.Event.Actor {

                public func wait(exit process: borrowing Kernel.Descriptor) async throws(Kernel.Event.Failure) {
                    let registration: Registration
                    do throws(Kernel.Event.Failure) {
                        registration = try register(lent: process)
                    } catch {
                        guard case .right(.platform(.EEXIST)) = error else { throw error }
                        try await wait(duplicating: process)
                        return
                    }
                    try await wait(ending: registration, on: process)
                }

                private func wait(duplicating process: borrowing Kernel.Descriptor) async throws(Kernel.Event.Failure) {
                    let duplicate: Kernel.Descriptor
                    do throws(Kernel.Descriptor.Duplicate.Error) {
                        duplicate = try Kernel.Descriptor.Duplicate.duplicate(process)
                    } catch {
                        throw .right(.invalidDescriptor)
                    }
                    let registration = try register(lent: duplicate)
                    try await wait(ending: registration, on: duplicate)
                }

                private func wait(
                    ending registration: consuming Registration,
                    on process: borrowing Kernel.Descriptor
                ) async throws(Kernel.Event.Failure) {
                    let result: Result<Void, Kernel.Event.Failure>
                    do throws(Kernel.Event.Failure) {
                        try await wait(registration, for: .read)
                        result = .success(())
                    } catch {
                        result = .failure(error)
                    }
                    deregister(registration, lent: process)
                    try result.get()
                }
            }
        #endif

        extension Kernel.Event.Actor {

            public func register(
                _ descriptor: consuming Kernel.Descriptor,
                for interest: Kernel.Event.Interest
            ) throws(Kernel.Event.Failure) -> Kernel.Event.Registration {
                guard state.phase == .running else { throw .left(.shutdown) }
                do throws(Kernel.File.Control.Error) {
                    try Kernel.File.Control.set(descriptor, blocking: .disabled)
                } catch {
                    switch error {
                    case .handle: throw .right(.invalidDescriptor)
                    case .platform(let error): throw .right(.platform(error.code))
                    }
                }
                if interest.contains(.write) { Self.survives }
                let id: Kernel.Event.ID
                do throws(Kernel.Event.Driver.Error) {
                    id = try polling.loop.waitSource.source.register(lent: descriptor, interest: interest)
                } catch {
                    throw .right(Kernel.Event.Error(error))
                }
                let entry = Kernel.Event.Registration.Entry(id: id, descriptor: descriptor)
                state.watched[id] = Kernel.Event.Registration.Watched(entry: entry)
                return Kernel.Event.Registration(entry: entry, events: self)
            }

            func wait(
                next interest: Kernel.Event.Interest,
                on entry: Kernel.Event.Registration.Entry
            ) async throws(Kernel.Event.Failure) {
                guard state.phase == .running else { throw .left(.shutdown) }
                guard !Task.isCancelled, !entry.cancelled.load(ordering: .acquiring) else { throw .left(.cancelled) }
                if state.modify(watched: entry.id, { $0.claim(interest) }) == true { return }
                try await wait(for: interest, on: entry, since: entry.count.load(ordering: .acquiring))
            }

            func wait(
                for interest: Kernel.Event.Interest,
                on entry: Kernel.Event.Registration.Entry,
                since seen: UInt64
            ) async throws(Kernel.Event.Failure) {
                guard state.phase == .running else { throw .left(.shutdown) }
                guard entry.count.load(ordering: .acquiring) == seen else { return }
                guard !Task.isCancelled, !entry.cancelled.load(ordering: .acquiring) else { throw .left(.cancelled) }

                state.tokens &+= 1
                let token = state.tokens
                let outcome = await withTaskCancellationHandler {
                    await unsafe withUnsafeContinuation { (continuation: UnsafeContinuation<Edge.Outcome, Never>) in
                        let waiter = unsafe Kernel.Event.Registration.Waiter(interest: interest, token: token, continuation: continuation)
                        state.modify(watched: entry.id) { $0.add(waiter) }
                    }
                } onCancel: {
                    send(.cancel(entry.id, token: token))
                }
                switch outcome {
                case .ready: return
                case .cancelled: throw .left(.cancelled)
                case .ended: throw .left(.shutdown)
                }
            }

            nonisolated func remove(_ id: Kernel.Event.ID) {
                send(.remove(id))
            }

            nonisolated func cancel(_ id: Kernel.Event.ID) {
                send(.end(id))
            }

            func settle() {
                state.receive()
            }

            nonisolated private func send(_ message: Kernel.Event.Registration.Message) {
                state.messages.withLock { $0.append(message) }
                polling.wake()
            }
        }

        extension Kernel.Event.Actor {

            static let survives: Void = {
                do throws(Kernel.Signal.Error) {
                    guard case .default = unsafe try Kernel.Signal.Action.get(signal: .pipe).handler else { return }
                    unsafe try Kernel.Signal.Action.set(
                        signal: .pipe,
                        Kernel.Signal.Action.Configuration(handler: .custom { _ in }, flags: .restart)
                    )
                } catch {
                }
            }()
        }
    #endif
#endif
