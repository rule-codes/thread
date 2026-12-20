public import Kernel_Event
#if Event
    #if !os(Windows)
        import Kernel
        import Synchronization
        import Thread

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
                    id = try polling.source.register(lent: descriptor, interest: interest)
                } catch {
                    throw .right(Kernel.Event.Error(error))
                }
                let entry = Kernel.Event.Registration.Entry(id: id, descriptor: descriptor)
                state.watched[id] = Kernel.Event.Registration.Watched(entry: entry)
                return Kernel.Event.Registration(entry: entry, events: self)
            }

            func wait(
                for interest: Kernel.Event.Interest,
                on entry: Kernel.Event.Registration.Entry,
                since seen: UInt64
            ) async throws(Kernel.Event.Failure) {
                guard state.phase == .running else { throw .left(.shutdown) }
                guard entry.count.load(ordering: .acquiring) == seen else { return }
                guard !Task.isCancelled else { throw .left(.cancelled) }

                state.tokens &+= 1
                let token = state.tokens
                let outcome = await withTaskCancellationHandler {
                    await unsafe withUnsafeContinuation { (continuation: UnsafeContinuation<Edge.Outcome, Never>) in
                        unsafe state.watched[entry.id]?.waiters.append(
                            Kernel.Event.Registration.Waiter(interest: interest, token: token, continuation: continuation)
                        )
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

            func settle() {
                state.receive()
            }

            nonisolated private func send(_ message: Kernel.Event.Registration.Message) {
                state.messages.withLock { $0.append(message) }
                polling.wake()
            }
        }
    #endif
#endif
