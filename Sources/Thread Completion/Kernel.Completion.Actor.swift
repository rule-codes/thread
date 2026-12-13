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

        extension Kernel.Completion {

            public actor Actor {

                nonisolated private let completion: Thread.Executor.Completion

                private var entries: Registry = Registry()

                private var _nextID: UInt64 = 1

                public init(
                    maxCompletionsPerPoll: Kernel.Completion.Event.Count = 256
                ) throws(Kernel.Completion.Error) {
                    let kernel: Kernel.Completion = try Kernel.Completion.platform()
                    let handle = Handle()
                    self.completion = Thread.Executor.Completion(
                        kernel: consume kernel,
                        maxCompletionsPerPoll: maxCompletionsPerPoll.underlying,
                        tick: { poll in .init(actorHandle: handle, poll: poll) }
                    )
                    handle.bind(self)
                }

                public init(
                    kernel: consuming Kernel.Completion,
                    maxCompletionsPerPoll: Kernel.Completion.Event.Count = 256
                ) {
                    let handle = Handle()
                    self.completion = Thread.Executor.Completion(
                        kernel: consume kernel,
                        maxCompletionsPerPoll: maxCompletionsPerPoll.underlying,
                        tick: { poll in .init(actorHandle: handle, poll: poll) }
                    )
                    handle.bind(self)
                }

                deinit {
                    completion.shutdown()
                }
            }
        }

        extension Kernel.Completion.Actor {

            // swift-format-ignore: UseShorthandTypeNames
            private typealias Registry = Dictionary::Dictionary<  // swiftlint:disable:this syntactic_sugar
                Kernel.Completion.Token, Kernel.Completion.Entry
            >
        }

        extension Thread.Executor.Completion.Outcome {

            init(
                actorHandle: Kernel.Completion.Actor.Handle,
                poll: ((Span<Kernel.Completion.Event>) -> Void) throws(Kernel.Completion.Error) -> Void
            ) {
                guard let bound = actorHandle.actor else {
                    self = .continue
                    return
                }
                guard let actor = bound else {
                    self = .halt
                    return
                }

                do throws(Kernel.Completion.Error) {
                    try poll { events in
                        // swift-linter:disable:next isolation assumption
                        // REASON: `tick` runs on the completion thread, which is this actor's executor.
                        actor.assumeIsolated { isolatedSelf in
                            isolatedSelf.dispatch(events)
                        }
                    }
                    self = .continue
                } catch {

                    self = .continue
                }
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

            private func generateID() -> Kernel.Completion.Token {
                let raw = _nextID
                _nextID &+= 1
                return Kernel.Completion.Token(raw)
            }
        }

        extension Kernel.Completion.Actor {

            fileprivate func dispatch(_ events: Span<Kernel.Completion.Event>) {
                for index in events.indices {
                    let event = events[index]
                    if let entry = entries.remove(forKey: event.token) {
                        if entry.flag.isSet && !event.result.isSuccess {
                            entry.cancel()
                        } else {
                            entry.resolve(with: event)
                        }
                    }
                }
            }

            private func cleanup() {
                var remainingIDs: [Kernel.Completion.Token] = []
                entries.forEach { id, _ in
                    remainingIDs.append(id)
                }
                for id in remainingIDs {
                    if let entry = entries.remove(forKey: id) {
                        entry.cancel()
                    }
                }
            }
        }

        extension Kernel.Completion.Actor {

            private func submit(
                _ entry: consuming Kernel.Completion.Entry
            ) throws(Kernel.Completion.Error) {
                let id = entry.id
                let submission = Kernel.Completion.Submission(
                    opcode: entry.opcode,
                    token: id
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

                entries.insert(key: id, value: consume entry)
            }
        }

        extension Kernel.Completion.Actor {

            public func submit<R>(
                _ opcode: Kernel.Completion.Submission.Opcode,
                descriptor: consuming Kernel.Descriptor? = nil,
                mapEvent: (Kernel.Completion.Event) throws(Kernel.Completion.Failure) -> R
            ) async throws(Kernel.Completion.Failure) -> R {
                let id = generateID()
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
                                flag: flag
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
                flag: Kernel.Completion.Cancellation
            ) async throws(Kernel.Completion.Error) -> Kernel.Completion.Event? {
                var submitError: Kernel.Completion.Error? = nil
                let event: Kernel.Completion.Event? = await withCheckedContinuation {
                    (c: CheckedContinuation<Kernel.Completion.Event?, Never>) in
                    let entry = Kernel.Completion.Entry(
                        id: id,
                        opcode: opcode,
                        descriptor: consume descriptor,
                        flag: flag,
                        continuation: c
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
                let cancelID = generateID()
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

    #endif
#endif
