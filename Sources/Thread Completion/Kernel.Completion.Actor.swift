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
        import Synchronization
        import Thread_Lease

        extension Kernel.Completion {

            public actor Actor {

                nonisolated let completion: Thread.Executor.Completion

                let state: State

                nonisolated let stopped = Atomic<Bool>(false)

                public init(
                    maxCompletionsPerPoll: Kernel.Completion.Event.Count = 256
                ) throws(Kernel.Completion.Error) {
                    let kernel: Kernel.Completion = try Kernel.Completion.platform()
                    self.init(kernel: consume kernel, maxCompletionsPerPoll: maxCompletionsPerPoll)
                }

                public init(
                    kernel: consuming Kernel.Completion,
                    maxCompletionsPerPoll: Kernel.Completion.Event.Count = 256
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
                    state.reserve?.close()
                    completion.shutdown()
                }
            }
        }

        extension Thread.Executor.Completion.Outcome {

            init(
                state: Kernel.Completion.Actor.State,
                poll: ((Span<Kernel.Completion.Event>) -> Void) throws(Kernel.Completion.Error) -> Void
            ) {
                do throws(Kernel.Completion.Error) {
                    try poll { events in state.dispatch(events) }
                } catch {
                }
                self = .continue
            }
        }

        extension Kernel.Completion.Actor {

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

        extension Kernel.Completion.Actor {

            public static func shared() throws(Kernel.Completion.Error) -> Kernel.Completion.Actor {
                try _shared.get()
            }

            private static let _shared: Result<Kernel.Completion.Actor, Kernel.Completion.Error> = {
                do throws(Kernel.Completion.Error) {
                    return .success(try Kernel.Completion.Actor())
                } catch {
                    return .failure(error)
                }
            }()
        }

        extension Kernel.Completion.Actor {

            private func submit(
                to kernel: borrowing Kernel.Completion,
                _ submission: Kernel.Completion.Submission,
                target: borrowing Kernel.Descriptor
            ) throws(Kernel.Completion.Error) {
                do throws(Kernel.Completion.Error) {
                    try kernel.submit(submission, target: target)
                } catch .submissionQueueFull {
                    _ = try kernel.flush()
                    try kernel.submit(submission, target: target)
                }
                state.submitted &+= 1
            }

            private func submit(
                to kernel: borrowing Kernel.Completion,
                _ submission: Kernel.Completion.Submission
            ) throws(Kernel.Completion.Error) {
                do throws(Kernel.Completion.Error) {
                    try kernel.submit(submission)
                } catch .submissionQueueFull {
                    _ = try kernel.flush()
                    try kernel.submit(submission)
                }
                state.submitted &+= 1
            }

            private func submit(
                _ entry: consuming Kernel.Completion.Entry
            ) throws(Kernel.Completion.Error) {
                let id = entry.id
                let submission = Kernel.Completion.Submission(
                    opcode: entry.opcode,
                    token: id,
                    bufferGroup: entry.group,
                    flags: entry.flags
                )

                var submitError: Kernel.Completion.Error? = nil

                if let descriptor = entry.descriptor.take() {
                    do throws(Kernel.Completion.Error) {
                        try submit(to: completion.kernel, submission, target: descriptor)
                    } catch let e {
                        submitError = e
                    }
                    entry.descriptor = consume descriptor
                } else {
                    do throws(Kernel.Completion.Error) {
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

        extension Kernel.Completion.Actor {

            public func submit<R>(
                _ opcode: Kernel.Completion.Submission.Opcode,
                descriptor: consuming Kernel.Descriptor? = nil,
                group: Kernel.Completion.Buffer.Group = .none,
                flags: Kernel.Completion.Submission.Options = [],
                mapEvent: (Kernel.Completion.Event) throws(Kernel.Completion.Failure) -> R
            ) async throws(Kernel.Completion.Failure) -> R {
                guard !isShutdown else { throw .shutdown }
                let id = state.token()
                var submitError: Kernel.Completion.Error? = nil

                let event: Kernel.Completion.Event? = await withTaskCancellationHandler {
                    await unsafe withUnsafeContinuation {
                        (continuation: UnsafeContinuation<Kernel.Completion.Event?, Never>) in
                        let entry = unsafe Kernel.Completion.Entry(
                            id: id,
                            opcode: opcode,
                            descriptor: descriptor.take(),
                            group: group,
                            continuation: continuation,
                            flags: flags
                        )
                        do throws(Kernel.Completion.Error) {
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
                    throw isShutdown ? .shutdown : .cancelled
                }
                return try mapEvent(event)
            }

            private func cancel(_ target: Kernel.Completion.Token) {
                guard state.entries.modify(forKey: target, { $0.cancelled = true }) != nil else { return }
                submit(cancel: target)
            }

            private func submit(cancel target: Kernel.Completion.Token) {
                let submission = Kernel.Completion.Submission(opcode: .cancel(target: target), token: state.token())
                do throws(Kernel.Completion.Error) {
                    try submit(to: completion.kernel, submission)
                } catch {
                }
            }
        }

        extension Kernel.Completion.Actor {

            public func submit<R>(
                _ opcode: Kernel.Completion.Submission.Opcode,
                on descriptor: borrowing Kernel.Descriptor,
                group: Kernel.Completion.Buffer.Group = .none,
                flags: Kernel.Completion.Submission.Options = [],
                mapEvent: (Kernel.Completion.Event) throws(Kernel.Completion.Failure) -> R
            ) async throws(Kernel.Completion.Failure) -> R {
                guard !isShutdown else { throw .shutdown }
                let id = state.token()
                let submission = Kernel.Completion.Submission(
                    opcode: opcode,
                    token: id,
                    bufferGroup: group,
                    flags: flags
                )
                do throws(Kernel.Completion.Error) {
                    try submit(to: completion.kernel, submission, target: descriptor)
                } catch {
                    throw .kernel(error)
                }

                let event: Kernel.Completion.Event? = await withTaskCancellationHandler {
                    await unsafe withUnsafeContinuation {
                        (continuation: UnsafeContinuation<Kernel.Completion.Event?, Never>) in
                        let entry = unsafe Kernel.Completion.Entry(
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
                    throw isShutdown ? .shutdown : .cancelled
                }
                return try mapEvent(event)
            }
        }

        #if os(Linux)
            extension Kernel.Completion.Actor {

                public func start(
                    _ opcode: Kernel.Completion.Submission.Opcode,
                    on descriptor: borrowing Kernel.Descriptor,
                    group: Kernel.Completion.Buffer.Group = .none,
                    flags: Kernel.Completion.Submission.Options = []
                ) throws(Kernel.Completion.Failure) -> Series {
                    guard !isShutdown else { throw .shutdown }
                    let token = state.token()
                    let submission = Kernel.Completion.Submission(
                        opcode: opcode,
                        token: token,
                        bufferGroup: group,
                        flags: flags.union(.multishot)
                    )
                    do throws(Kernel.Completion.Error) {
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
                ) async throws(Kernel.Completion.Failure) -> Kernel.Completion.Event? {
                    while true {
                        guard !isShutdown else { throw .shutdown }
                        if let event = series.take() {
                            if series.cancelled && !event.flags.contains(.more) && !event.result.isSuccess {
                                throw .cancelled
                            }
                            return event
                        }
                        if series.delivered { return nil }
                        if reap() { continue }
                        await withTaskCancellationHandler {
                            await unsafe withUnsafeContinuation { (continuation: UnsafeContinuation<Void, Never>) in
                                unsafe series.waiters.append(continuation)
                            }
                        } onCancel: {
                            Task { await self.cancel(series) }
                        }
                    }
                }

                private func reap() -> Bool {
                    var events: [Kernel.Completion.Event] = []
                    _ = completion.kernel.drain { events.append($0) }
                    guard !events.isEmpty else { return false }
                    state.dispatch(events.span)
                    return true
                }

                public func cancel(_ series: Series) {
                    guard !series.delivered, !series.cancelled else { return }
                    series.cancelled = true
                    submit(cancel: series.token)
                }

                public func abandon(_ series: Series) async {
                    series.abandoned = true
                    while let event = series.take() {
                        state.discard(event, of: series)
                    }
                    cancel(series)
                    while !series.delivered {
                        await unsafe withUnsafeContinuation { (continuation: UnsafeContinuation<Void, Never>) in
                            unsafe series.waiters.append(continuation)
                        }
                    }
                }

                nonisolated public func release(_ series: Series) {
                    Task { await self.abandon(series) }
                }
            }
        #endif

        extension Kernel.Completion.Actor {

            public func pool(count: Memory.Pool.Count, size: Memory.Address.Count) {
                state.reserve?.close()
                state.reserve = Kernel.Lease.Reserve(count: count, size: size)
            }

            nonisolated public var isShutdown: Bool { stopped.load(ordering: .acquiring) }

            public func shutdown() async {
                stopped.store(true, ordering: .releasing)
                var waiting: [Kernel.Completion.Token] = []
                state.entries.forEach { token, _ in waiting.append(token) }
                for token in waiting { cancel(token) }
                #if os(Linux)
                    var series: [Series] = []
                    state.series.forEach { _, each in series.append(each) }
                    for each in series {
                        cancel(each)
                        each.wake()
                    }
                #endif
                state.reserve?.close()
                state.reserve = nil
            }

            public var group: Kernel.Completion.Buffer.Group { state.group }

            public func provide(
                group: Kernel.Completion.Buffer.Group,
                count: Memory.Pool.Count,
                size: Memory.Address.Count
            ) throws(Kernel.Completion.Error) {
                let supply = try completion.kernel.provide(group: group, count: count, size: size)
                state.group = group
                state.home.hold(supply)
            }

            public func register(
                slots count: Memory.Pool.Count,
                size: Memory.Address.Count
            ) throws(Kernel.Completion.Error) {
                let slots = try completion.kernel.register(slots: count, size: size)
                state.home.hold(slots)
            }
        }

        extension Kernel.Completion.Actor {

            public func lease(
                minimum: Memory.Address.Count
            ) async throws(Kernel.Lease.Error) -> Kernel.Lease {
                guard !isShutdown else { throw .shutdown }
                guard let reserve = state.reserve else { throw .absent }
                return try await reserve.lease(minimum: minimum)
            }

            public func lease(
                slot minimum: Memory.Address.Count
            ) throws(Kernel.Lease.Error) -> Kernel.Lease {
                let home = state.home
                let (slot, address, capacity) = try home.slot(minimum: minimum)
                // SAFETY: the address is the slot's own, in memory the home keeps while a lease holds the slot.
                return unsafe Kernel.Lease(
                    origin: .registered(slot, home),
                    base: UnsafeMutableRawPointer(mutating: address.pointer),
                    capacity: capacity,
                    count: 0
                )
            }

            public func lease(
                _ event: Kernel.Completion.Event
            ) throws(Kernel.Lease.Error) -> Kernel.Lease? {
                try state.home.lease(event)
            }
        }

        extension Kernel.Completion.Actor {

            public func read(
                into lease: inout Kernel.Lease,
                from descriptor: consuming Kernel.Descriptor,
                offset: Kernel.File.Offset? = nil
            ) async throws(Kernel.Completion.Failure) -> Cardinal {
                let length = Memory.Address.Count(UInt(lease.capacity))
                let opcode: Kernel.Completion.Submission.Opcode =
                    if let slot = lease.slot {
                        .registered(.read(slot: slot, length: length, offset: offset))
                    } else {
                        unsafe .read(address: Memory.Address(lease.base), length: length, offset: offset)
                    }
                let count = try await submit(opcode, descriptor: consume descriptor) {
                    event throws(Kernel.Completion.Failure) in
                    if let error = event.result.failure { throw Kernel.Completion.Failure(error) }
                    guard let value = event.result.value else {
                        preconditionFailure("a completion without a failure carries a value")
                    }
                    return Int(value)
                }
                lease.filled(count)
                return Cardinal(UInt(count))
            }

            public func write(
                from lease: borrowing Kernel.Lease,
                to descriptor: consuming Kernel.Descriptor,
                offset: Kernel.File.Offset? = nil
            ) async throws(Kernel.Completion.Failure) -> Cardinal {
                let length = Memory.Address.Count(UInt(lease.count))
                let opcode: Kernel.Completion.Submission.Opcode =
                    if let slot = lease.slot {
                        .registered(.write(slot: slot, length: length, offset: offset))
                    } else {
                        unsafe .write(address: Memory.Address(lease.base), length: length, offset: offset)
                    }
                let count = try await submit(opcode, descriptor: consume descriptor) {
                    event throws(Kernel.Completion.Failure) in
                    if let error = event.result.failure { throw Kernel.Completion.Failure(error) }
                    guard let value = event.result.value else {
                        preconditionFailure("a completion without a failure carries a value")
                    }
                    return Int(value)
                }
                return Cardinal(UInt(count))
            }

            #if os(Linux)
                public func receive(
                    from descriptor: consuming Kernel.Descriptor
                ) async throws(Kernel.Completion.Failure) -> Kernel.Lease? {
                    let event = try await submit(
                        .receive(address: 0, length: 0),
                        descriptor: consume descriptor,
                        group: state.group,
                        flags: .bufferSelect
                    ) { event throws(Kernel.Completion.Failure) in
                        if let error = event.result.failure { throw Kernel.Completion.Failure(error) }
                        return event
                    }
                    do throws(Kernel.Lease.Error) {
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
                    _ lease: inout Kernel.Lease,
                    on descriptor: borrowing Kernel.Descriptor
                ) async throws(Kernel.Completion.Failure) -> Kernel.Completion.Event {
                    guard !isShutdown else { throw .shutdown }
                    let id = state.token()
                    let submission = unsafe Kernel.Completion.Submission(
                        opcode: .send(
                            address: Memory.Address(lease.base),
                            length: Memory.Address.Count(UInt(lease.count))
                        ),
                        token: id,
                        flags: .pinned
                    )
                    let notice = Notice()
                    state.notices.insert(key: id, value: notice)
                    do throws(Kernel.Completion.Error) {
                        try submit(to: completion.kernel, submission, target: descriptor)
                    } catch {
                        _ = state.notices.remove(forKey: id)
                        throw .kernel(error)
                    }

                    let event: Kernel.Completion.Event? = await withTaskCancellationHandler {
                        await unsafe withUnsafeContinuation {
                            (continuation: UnsafeContinuation<Kernel.Completion.Event?, Never>) in
                            let entry = unsafe Kernel.Completion.Entry(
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
                        throw isShutdown ? .shutdown : .cancelled
                    }
                    return event
                }
            #endif
        }
    #endif
#endif
