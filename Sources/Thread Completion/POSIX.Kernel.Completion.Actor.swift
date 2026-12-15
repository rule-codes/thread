#if Completion
    #if !os(Windows)

        import Kernel_Completion
        public import Thread
        import Memory
        import Dictionary
        import Hash_Table_Indexed
        import Buffer
        import Buffer_Linear
        import Storage
        import Thread_Lease

        extension POSIX.Kernel.Completion {

            public actor Actor {

                nonisolated let completion: Thread.Executor.Completion

                let state: State

                public init(
                    maxCompletionsPerPoll: POSIX.Kernel.Completion.Event.Count = 256
                ) throws(POSIX.Kernel.Completion.Error) {
                    let kernel: POSIX.Kernel.Completion = try POSIX.Kernel.Completion.platform()
                    self.init(kernel: consume kernel, maxCompletionsPerPoll: maxCompletionsPerPoll)
                }

                public init(
                    kernel: consuming POSIX.Kernel.Completion,
                    maxCompletionsPerPoll: POSIX.Kernel.Completion.Event.Count = 256
                ) {
                    let state = State()
                    self.state = state
                    self.completion = Thread.Executor.Completion(
                        kernel: consume kernel,
                        maxCompletionsPerPoll: maxCompletionsPerPoll.underlying,
                        tick: { poll in .init(state: state, poll: poll) }
                    )
                }

                deinit {
                    completion.shutdown()
                }
            }
        }

        extension Thread.Executor.Completion.Outcome {

            init(
                state: POSIX.Kernel.Completion.Actor.State,
                poll: ((Span<POSIX.Kernel.Completion.Event>) -> Void) throws(POSIX.Kernel.Completion.Error) -> Void
            ) {
                do throws(POSIX.Kernel.Completion.Error) {
                    try poll { events in state.dispatch(events) }
                } catch {
                }
                self = .continue
            }
        }

        extension POSIX.Kernel.Completion.Actor {

            nonisolated public var unownedExecutor: UnownedSerialExecutor {
                unsafe completion.asUnownedSerialExecutor()
            }

            nonisolated public var hops: Cardinal {
                completion.hops.capture()
            }

            nonisolated public var executor: Thread.Executor.Completion {
                completion
            }

            public var submissions: Cardinal {
                Cardinal(state.submitted)
            }

            #if os(Linux)
                public var notices: Cardinal {
                    Cardinal(state.noticed)
                }
            #endif
        }

        extension POSIX.Kernel.Completion.Actor {

            public static func shared() throws(POSIX.Kernel.Completion.Error) -> POSIX.Kernel.Completion.Actor {
                try _shared.get()
            }

            private static let _shared: Result<POSIX.Kernel.Completion.Actor, POSIX.Kernel.Completion.Error> = {
                do throws(POSIX.Kernel.Completion.Error) {
                    return .success(try POSIX.Kernel.Completion.Actor())
                } catch {
                    return .failure(error)
                }
            }()
        }

        extension POSIX.Kernel.Completion.Actor {

            private func submit(
                to kernel: borrowing POSIX.Kernel.Completion,
                _ submission: POSIX.Kernel.Completion.Submission,
                target: borrowing POSIX.Kernel.Descriptor
            ) throws(POSIX.Kernel.Completion.Error) {
                try kernel.submit(submission, target: target)
                state.submitted &+= 1
            }

            private func submit(
                to kernel: borrowing POSIX.Kernel.Completion,
                _ submission: POSIX.Kernel.Completion.Submission
            ) throws(POSIX.Kernel.Completion.Error) {
                try kernel.submit(submission)
                state.submitted &+= 1
            }

            private func submit(
                _ entry: consuming POSIX.Kernel.Completion.Entry
            ) throws(POSIX.Kernel.Completion.Error) {
                let id = entry.id
                let submission = POSIX.Kernel.Completion.Submission(
                    opcode: entry.opcode,
                    token: id,
                    bufferGroup: entry.group,
                    flags: entry.flags
                )

                var submitError: POSIX.Kernel.Completion.Error? = nil

                if let descriptor = entry.descriptor.take() {
                    do throws(POSIX.Kernel.Completion.Error) {
                        try submit(to: completion.kernel, submission, target: descriptor)
                    } catch let e {
                        submitError = e
                    }
                    entry.descriptor = consume descriptor
                } else {
                    do throws(POSIX.Kernel.Completion.Error) {
                        try submit(to: completion.kernel, submission)
                    } catch let e {
                        submitError = e
                    }
                }

                if let err = submitError {
                    entry.cancel()
                    throw err
                }

                state.entries.insert(key: id, value: consume entry)
            }
        }

        extension POSIX.Kernel.Completion.Actor {

            public func submit<R>(
                _ opcode: POSIX.Kernel.Completion.Submission.Opcode,
                descriptor: consuming POSIX.Kernel.Descriptor? = nil,
                group: POSIX.Kernel.Completion.Buffer.Group = .none,
                flags: POSIX.Kernel.Completion.Submission.Options = [],
                mapEvent: (POSIX.Kernel.Completion.Event) throws(POSIX.Kernel.Completion.Failure) -> R
            ) async throws(POSIX.Kernel.Completion.Failure) -> R {
                let id = state.token()
                var submitError: POSIX.Kernel.Completion.Error? = nil

                let event: POSIX.Kernel.Completion.Event? = await withTaskCancellationHandler {
                    await unsafe withUnsafeContinuation {
                        (continuation: UnsafeContinuation<POSIX.Kernel.Completion.Event?, Never>) in
                        let entry = unsafe POSIX.Kernel.Completion.Entry(
                            id: id,
                            opcode: opcode,
                            descriptor: descriptor.take(),
                            group: group,
                            continuation: continuation,
                            flags: flags
                        )
                        do throws(POSIX.Kernel.Completion.Error) {
                            try self.submit(consume entry)
                        } catch {
                            submitError = error
                        }
                    }
                } onCancel: {
                    Task { await self.cancel(id) }
                }

                if let submitError {
                    throw .kernel(submitError)
                }
                guard let event else {
                    throw .cancelled
                }
                return try mapEvent(event)
            }

            private func cancel(_ target: POSIX.Kernel.Completion.Token) async {
                guard state.entries.modify(forKey: target, { $0.cancelled = true }) != nil else { return }
                await submit(cancel: target)
            }

            private func submit(cancel target: POSIX.Kernel.Completion.Token) async {
                let id = state.token()
                let _: POSIX.Kernel.Completion.Event? = await unsafe withUnsafeContinuation {
                    (continuation: UnsafeContinuation<POSIX.Kernel.Completion.Event?, Never>) in
                    let entry = unsafe POSIX.Kernel.Completion.Entry(
                        id: id,
                        opcode: .cancel(target: target),
                        descriptor: nil,
                        continuation: continuation
                    )
                    do throws(POSIX.Kernel.Completion.Error) {
                        try self.submit(consume entry)
                    } catch {
                    }
                }
            }
        }

        extension POSIX.Kernel.Completion.Actor {

            public func submit<R>(
                _ opcode: POSIX.Kernel.Completion.Submission.Opcode,
                on descriptor: borrowing POSIX.Kernel.Descriptor,
                group: POSIX.Kernel.Completion.Buffer.Group = .none,
                flags: POSIX.Kernel.Completion.Submission.Options = [],
                mapEvent: (POSIX.Kernel.Completion.Event) throws(POSIX.Kernel.Completion.Failure) -> R
            ) async throws(POSIX.Kernel.Completion.Failure) -> R {
                let id = state.token()
                let submission = POSIX.Kernel.Completion.Submission(
                    opcode: opcode,
                    token: id,
                    bufferGroup: group,
                    flags: flags
                )
                do throws(POSIX.Kernel.Completion.Error) {
                    try submit(to: completion.kernel, submission, target: descriptor)
                } catch {
                    throw .kernel(error)
                }

                let event: POSIX.Kernel.Completion.Event? = await withTaskCancellationHandler {
                    await unsafe withUnsafeContinuation {
                        (continuation: UnsafeContinuation<POSIX.Kernel.Completion.Event?, Never>) in
                        let entry = unsafe POSIX.Kernel.Completion.Entry(
                            id: id,
                            opcode: opcode,
                            descriptor: nil,
                            group: group,
                            continuation: continuation,
                            flags: flags
                        )
                        self.state.entries.insert(key: id, value: consume entry)
                    }
                } onCancel: {
                    Task { await self.cancel(id) }
                }

                guard let event else {
                    throw .cancelled
                }
                return try mapEvent(event)
            }
        }

        #if os(Linux)
            extension POSIX.Kernel.Completion.Actor {

                public func start(
                    _ opcode: POSIX.Kernel.Completion.Submission.Opcode,
                    on descriptor: borrowing POSIX.Kernel.Descriptor,
                    group: POSIX.Kernel.Completion.Buffer.Group = .none,
                    flags: POSIX.Kernel.Completion.Submission.Options = []
                ) throws(POSIX.Kernel.Completion.Failure) -> Series {
                    let token = state.token()
                    let submission = POSIX.Kernel.Completion.Submission(
                        opcode: opcode,
                        token: token,
                        bufferGroup: group,
                        flags: flags.union(.multishot)
                    )
                    do throws(POSIX.Kernel.Completion.Error) {
                        try submit(to: completion.kernel, submission, target: descriptor)
                    } catch {
                        throw .kernel(error)
                    }
                    let series = Series(token: token, opcode: opcode)
                    state.series.insert(key: token, value: series)
                    return series
                }

                public func next(
                    _ series: Series
                ) async throws(POSIX.Kernel.Completion.Failure) -> POSIX.Kernel.Completion.Event? {
                    while true {
                        if let event = series.take() {
                            if series.cancelled && !event.flags.contains(.more) && !event.result.isSuccess {
                                throw .cancelled
                            }
                            return event
                        }
                        if series.delivered { return nil }
                        await withTaskCancellationHandler {
                            await unsafe withUnsafeContinuation { (continuation: UnsafeContinuation<Void, Never>) in
                                unsafe series.waiters.append(continuation)
                            }
                        } onCancel: {
                            Task { await self.cancel(series) }
                        }
                    }
                }

                public func cancel(_ series: Series) async {
                    guard !series.delivered, !series.cancelled else { return }
                    series.cancelled = true
                    await submit(cancel: series.token)
                }

                public func abandon(_ series: Series) async {
                    series.abandoned = true
                    while let event = series.take() {
                        state.discard(event, of: series)
                    }
                    await cancel(series)
                }
            }
        #endif

        extension POSIX.Kernel.Completion.Actor {

            public func pool(count: Memory.Pool.Count, size: Memory.Address.Count) {
                state.reserve = POSIX.Kernel.Lease.Reserve(count: count, size: size)
            }

            public func shutdown() async {
                guard let reserve = state.reserve else { return }
                state.reserve = nil
                await reserve.shutdown()
            }

            public func provide(
                group: POSIX.Kernel.Completion.Buffer.Group,
                count: Memory.Pool.Count,
                size: Memory.Address.Count
            ) throws(POSIX.Kernel.Completion.Error) {
                let supply = try completion.kernel.provide(group: group, count: count, size: size)
                state.group = group
                state.home.hold(supply)
            }

            public func register(
                slots count: Memory.Pool.Count,
                size: Memory.Address.Count
            ) throws(POSIX.Kernel.Completion.Error) {
                let slots = try completion.kernel.register(slots: count, size: size)
                state.home.hold(slots)
            }
        }

        extension POSIX.Kernel.Completion.Actor {

            public func lease(
                minimum: Memory.Address.Count
            ) async throws(POSIX.Kernel.Lease.Error) -> POSIX.Kernel.Lease {
                guard let reserve = state.reserve else { throw .absent }
                return try await reserve.lease(minimum: minimum)
            }

            public func lease(
                slot minimum: Memory.Address.Count
            ) throws(POSIX.Kernel.Lease.Error) -> POSIX.Kernel.Lease {
                let home = state.home
                let (slot, address, capacity) = try home.slot(minimum: minimum)
                // SAFETY: the address is the slot's own, in memory the home keeps while a lease holds the slot.
                return unsafe POSIX.Kernel.Lease(
                    origin: .registered(slot, home),
                    base: UnsafeMutableRawPointer(mutating: address.pointer),
                    capacity: capacity,
                    count: 0
                )
            }

            public func lease(
                _ event: POSIX.Kernel.Completion.Event
            ) throws(POSIX.Kernel.Lease.Error) -> POSIX.Kernel.Lease? {
                try state.home.lease(event)
            }
        }

        extension POSIX.Kernel.Completion.Actor {

            public func read(
                into lease: inout POSIX.Kernel.Lease,
                from descriptor: consuming POSIX.Kernel.Descriptor,
                offset: POSIX.Kernel.File.Offset? = nil
            ) async throws(POSIX.Kernel.Completion.Failure) -> Cardinal {
                let length = Memory.Address.Count(UInt(lease.capacity))
                let opcode: POSIX.Kernel.Completion.Submission.Opcode =
                    if let slot = lease.slot {
                        .registered(.read(slot: slot, length: length, offset: offset))
                    } else {
                        unsafe .read(address: Memory.Address(lease.base), length: length, offset: offset)
                    }
                let count = try await submit(opcode, descriptor: consume descriptor) {
                    event throws(POSIX.Kernel.Completion.Failure) in
                    if let error = event.result.failure { throw POSIX.Kernel.Completion.Failure(error) }
                    guard let value = event.result.value else {
                        preconditionFailure("a completion without a failure carries a value")
                    }
                    return Int(value)
                }
                lease.filled(count)
                return Cardinal(UInt(count))
            }

            public func write(
                from lease: borrowing POSIX.Kernel.Lease,
                to descriptor: consuming POSIX.Kernel.Descriptor,
                offset: POSIX.Kernel.File.Offset? = nil
            ) async throws(POSIX.Kernel.Completion.Failure) -> Cardinal {
                let length = Memory.Address.Count(UInt(lease.count))
                let opcode: POSIX.Kernel.Completion.Submission.Opcode =
                    if let slot = lease.slot {
                        .registered(.write(slot: slot, length: length, offset: offset))
                    } else {
                        unsafe .write(address: Memory.Address(lease.base), length: length, offset: offset)
                    }
                let count = try await submit(opcode, descriptor: consume descriptor) {
                    event throws(POSIX.Kernel.Completion.Failure) in
                    if let error = event.result.failure { throw POSIX.Kernel.Completion.Failure(error) }
                    guard let value = event.result.value else {
                        preconditionFailure("a completion without a failure carries a value")
                    }
                    return Int(value)
                }
                return Cardinal(UInt(count))
            }

            #if os(Linux)
                public func receive(
                    from descriptor: consuming POSIX.Kernel.Descriptor
                ) async throws(POSIX.Kernel.Completion.Failure) -> POSIX.Kernel.Lease? {
                    let event = try await submit(
                        .receive(address: 0, length: 0),
                        descriptor: consume descriptor,
                        group: state.group,
                        flags: .bufferSelect
                    ) { event throws(POSIX.Kernel.Completion.Failure) in
                        if let error = event.result.failure { throw POSIX.Kernel.Completion.Failure(error) }
                        return event
                    }
                    do throws(POSIX.Kernel.Lease.Error) {
                        return try lease(event)
                    } catch {
                        switch error {
                        case .kernel(let error): throw .kernel(error)
                        case .exhausted: throw .kernel(.exhausted)
                        case .absent, .size, .shutdown, .cancelled: throw .kernel(.invalidSlot)
                        }
                    }
                }

                public func send(
                    _ lease: inout POSIX.Kernel.Lease,
                    on descriptor: borrowing POSIX.Kernel.Descriptor
                ) async throws(POSIX.Kernel.Completion.Failure) -> POSIX.Kernel.Completion.Event {
                    let id = state.token()
                    let submission = unsafe POSIX.Kernel.Completion.Submission(
                        opcode: .send(
                            address: Memory.Address(lease.base),
                            length: Memory.Address.Count(UInt(lease.count))
                        ),
                        token: id,
                        flags: .pinned
                    )
                    let notice = Notice()
                    state.notices.insert(key: id, value: notice)
                    do throws(POSIX.Kernel.Completion.Error) {
                        try submit(to: completion.kernel, submission, target: descriptor)
                    } catch {
                        _ = state.notices.remove(forKey: id)
                        throw .kernel(error)
                    }

                    let event: POSIX.Kernel.Completion.Event? = await withTaskCancellationHandler {
                        await unsafe withUnsafeContinuation {
                            (continuation: UnsafeContinuation<POSIX.Kernel.Completion.Event?, Never>) in
                            let entry = unsafe POSIX.Kernel.Completion.Entry(
                                id: id,
                                opcode: submission.opcode,
                                descriptor: nil,
                                continuation: continuation,
                                flags: submission.flags
                            )
                            self.state.entries.insert(key: id, value: consume entry)
                        }
                    } onCancel: {
                        Task { await self.cancel(id) }
                    }

                    await notice.wait()
                    guard let event else {
                        throw .cancelled
                    }
                    return event
                }
            #endif
        }
    #endif
#endif
