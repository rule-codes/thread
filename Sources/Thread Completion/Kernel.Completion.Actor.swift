#if Completion
    #if !os(Windows)

        import Kernel_Completion
        import Thread
        import Synchronization
        import Memory
        import Dictionary
        import Hash_Table_Indexed
        import Buffer
        import Buffer_Linear
        import Storage
        import Pool
        import Pool_Bounded

        extension Kernel.Completion {

            public actor Actor {

                nonisolated let completion: Thread.Executor.Completion

                let state: State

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
                        try completion.kernel.submit(submission, target: descriptor)
                    } catch let e {
                        submitError = e
                    }
                    entry.descriptor = consume descriptor
                } else {
                    do throws(Kernel.Completion.Error) {
                        try completion.kernel.submit(submission)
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
                let id = state.token()
                let flag = Kernel.Completion.Cancellation()
                let coord = CancelCoordinator()
                var cancelSubmitError: Kernel.Completion.Error? = nil

                let outcome: Result<Kernel.Completion.Event?, Kernel.Completion.Error> =
                    await withTaskCancellationHandler {

                        let result: Result<Kernel.Completion.Event?, Kernel.Completion.Error>
                        do throws(Kernel.Completion.Error) {
                            let received = try await awaitEvent(
                                id: id,
                                opcode: opcode,
                                descriptor: consume descriptor,
                                group: group,
                                flag: flag,
                                flags: flags
                            )
                            result = .success(received)
                        } catch {
                            result = .failure(error)
                        }
                        descriptor = nil

                        if let cancel = coord.settle() {
                            cancelSubmitError = await cancel.value
                        }

                        return result
                    } onCancel: {

                        coord.begin {
                            flag.set()
                            return Task { await self.submitAsyncCancel(targetID: id) }
                        }
                    }

                let event: Kernel.Completion.Event?
                switch outcome {
                case .success(let received):
                    event = received

                case .failure(let error):
                    throw .kernel(error)
                }

                guard let event else {
                    if let error = cancelSubmitError {
                        throw .kernel(error)
                    }
                    throw .cancelled
                }
                return try mapEvent(event)
            }

            private func awaitEvent(
                id: Kernel.Completion.Token,
                opcode: Kernel.Completion.Submission.Opcode,
                descriptor: consuming Kernel.Descriptor?,
                group: Kernel.Completion.Buffer.Group,
                flag: Kernel.Completion.Cancellation,
                flags: Kernel.Completion.Submission.Options
            ) async throws(Kernel.Completion.Error) -> Kernel.Completion.Event? {
                var submitError: Kernel.Completion.Error? = nil
                let event: Kernel.Completion.Event? = await withCheckedContinuation {
                    (c: CheckedContinuation<Kernel.Completion.Event?, Never>) in
                    let entry = Kernel.Completion.Entry(
                        id: id,
                        opcode: opcode,
                        descriptor: consume descriptor,
                        group: group,
                        flag: flag,
                        continuation: c,
                        flags: flags
                    )
                    descriptor = nil
                    do throws(Kernel.Completion.Error) {
                        try self.submit(consume entry)
                    } catch {
                        submitError = error
                    }
                }
                if let submitError {
                    throw submitError
                }
                return event
            }

            private func submitAsyncCancel(
                targetID: Kernel.Completion.Token
            ) async -> Kernel.Completion.Error? {
                let cancelID = state.token()
                let cancelFlag = Kernel.Completion.Cancellation()

                var submitError: Kernel.Completion.Error? = nil
                let _: Kernel.Completion.Event? = await withCheckedContinuation {
                    (c: CheckedContinuation<Kernel.Completion.Event?, Never>) in
                    let cancelEntry = Kernel.Completion.Entry(
                        id: cancelID,
                        opcode: .cancel(target: targetID),
                        descriptor: nil,
                        flag: cancelFlag,
                        continuation: c
                    )
                    do throws(Kernel.Completion.Error) {
                        try self.submit(consume cancelEntry)
                    } catch {
                        submitError = error
                    }
                }
                return submitError
            }
        }

        extension Kernel.Completion.Actor {

            fileprivate final class CancelCoordinator: Sendable {
                private let state = Mutex<(settled: Bool, cancel: Task<Kernel.Completion.Error?, Never>?)>((false, nil))
            }
        }

        extension Kernel.Completion.Actor.CancelCoordinator {

            fileprivate func begin(_ start: () -> Task<Kernel.Completion.Error?, Never>) {
                state.withLock { state in
                    guard !state.settled, state.cancel == nil else { return }
                    state.cancel = start()
                }
            }

            fileprivate func settle() -> Task<Kernel.Completion.Error?, Never>? {
                state.withLock { state in
                    state.settled = true
                    return state.cancel
                }
            }
        }

        extension Kernel.Completion.Actor {

            public func pool(count: Memory.Pool.Count, size: Memory.Address.Count) {
                let capacity: Pool.Capacity
                do throws(Pool.Error) {
                    capacity = try Pool.Capacity(count.underlying)
                } catch {
                    state.pool = nil
                    return
                }
                state.size = size
                state.pool = Pool.Bounded<Memory.Heap>(
                    capacity: capacity,
                    create: { () async throws(Pool.Lifecycle.Error) -> sending Memory.Heap in
                        Memory.Heap(byteCount: size, alignment: Memory.Page.size.alignment)
                    },
                    destroy: { _ in }
                )
            }

            public func shutdown() async {
                guard let pool = state.pool else { return }
                state.pool = nil
                await pool.shutdown()
            }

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
            ) async throws(Kernel.Completion.Lease.Error) -> Kernel.Completion.Lease {
                guard let pool = state.pool else { throw .absent }
                guard minimum <= state.size else { throw .size }
                let loan: Pool.Bounded<Memory.Heap>.Loan
                do throws(Pool.Lifecycle.Error) {
                    loan = try await pool.acquire()
                } catch {
                    switch error {
                    case .cancelled: throw .cancelled
                    case .shutdown, .creationFailed: throw .shutdown
                    }
                }
                // SAFETY: the heap of the loan stays where it is until the loan goes back, and the lease owns the loan.
                let base = unsafe UnsafeMutableRawPointer(mutating: Self.address(of: loan.resource).pointer)
                return unsafe Kernel.Completion.Lease(
                    origin: .pool(loan),
                    base: base,
                    capacity: Int(bitPattern: state.size),
                    count: 0
                )
            }

            public func lease(
                slot minimum: Memory.Address.Count
            ) throws(Kernel.Completion.Lease.Error) -> Kernel.Completion.Lease {
                let home = state.home
                let (slot, address, capacity) = try home.slot(minimum: minimum)
                // SAFETY: the address is the slot's own, in memory the home keeps while a lease holds the slot.
                return unsafe Kernel.Completion.Lease(
                    origin: .registered(slot, home),
                    base: UnsafeMutableRawPointer(mutating: address.pointer),
                    capacity: capacity,
                    count: 0
                )
            }

            public func lease(
                _ event: Kernel.Completion.Event
            ) throws(Kernel.Completion.Lease.Error) -> Kernel.Completion.Lease? {
                try state.home.lease(event)
            }
        }

        extension Kernel.Completion.Actor {

            private static func address(of heap: borrowing Memory.Heap) -> Memory.Address {
                heap.bytes.withUnsafeBytes { bytes in
                    guard let start = bytes.baseAddress else {
                        preconditionFailure("a heap of a pool has bytes")
                    }
                    return unsafe Memory.Address(start)
                }
            }

            public func read(
                into lease: inout Kernel.Completion.Lease,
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

            public func receive(
                from descriptor: consuming Kernel.Descriptor
            ) async throws(Kernel.Completion.Failure) -> Kernel.Completion.Lease? {
                let event = try await submit(
                    .receive(address: 0, length: 0),
                    descriptor: consume descriptor,
                    group: state.group,
                    flags: .bufferSelect
                ) { event throws(Kernel.Completion.Failure) in
                    if let error = event.result.failure { throw Kernel.Completion.Failure(error) }
                    return event
                }
                do throws(Kernel.Completion.Lease.Error) {
                    return try lease(event)
                } catch {
                    switch error {
                    case .kernel(let error): throw .kernel(error)
                    case .exhausted: throw .kernel(.exhausted)
                    case .absent, .size, .shutdown, .cancelled: throw .kernel(.invalidSlot)
                    }
                }
            }
        }
    #endif
#endif
