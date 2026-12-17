import Kernel_Event
#if Event
    #if !os(Windows)
        import Synchronization
        import Thread
        import Thread_Lease

        extension Kernel.Event.Actor {

            // swift-linter:disable:next unchecked sendable without reason
            // REASON: only the polling thread touches it: the loop's tick runs there, and so does every method of the actor, whose executor is that loop.
            final class State: @unchecked Sendable {
                var phase: Phase = .running
                var registrations: [Kernel.Event.ID: Pending] = [:]
                var edges: [Kernel.Event.ID: Edge] = [:]
                var watched: [Kernel.Event.ID: Kernel.Event.Registration.Watched] = [:]
                unowned var loop: Thread.Executor.Polling.Loop?
                var tokens: UInt64 = 0
                var reserve: Kernel.Lease.Reserve?

                // swift-linter:disable:next lock without reason
                // REASON: a task's cancellation handler runs on any thread and must not wait; it leaves its cancellation here, and the loop's thread takes them at its next tick.
                let cancellations = Mutex<[Kernel.Event.Actor.Edge.Cancellation]>([])

                // swift-linter:disable:next lock without reason
                // REASON: a cancelled task and the last release of a registration run on any thread and must not wait; they leave a message here, and the loop's thread takes it at its next tick.
                let messages = Mutex<[Kernel.Event.Registration.Message]>([])

                init() {}
            }
        }

        extension Kernel.Event.Actor.State {

            func dispatch(_ events: Span<Kernel.Event>) {
                for index in events.indices {
                    let event = events[index]
                    if let index = watched.index(forKey: event.id) {
                        watched.values[index].signal(event)
                        continue
                    }
                    if let edge = edges.index(forKey: event.id) {
                        edges.values[edge].signal(event)
                        continue
                    }
                    guard var registration = registrations[event.id] else { continue }
                    registration.latched.formUnion(registration.senders.drain(event: event, for: .read))
                    registration.latched.formUnion(registration.senders.drain(event: event, for: .write))
                    registration.latched.formUnion(registration.senders.drain(event: event, for: .priority))
                    if !Kernel.Event.Actor.Pending.Senders.changes.isEmpty {
                        registration.latched.formUnion(
                            registration.senders.drain(
                                event: event,
                                for: Kernel.Event.Actor.Pending.Senders.changes
                            )
                        )
                    }
                    registrations[event.id] = registration
                }
            }

            func cancel() {
                var taken: [Kernel.Event.Actor.Edge.Cancellation] = []
                cancellations.withLock { swap(&taken, &$0) }
                for cancellation in taken {
                    _ = modify(cancellation.id) { $0[cancellation.direction].cancel(token: cancellation.token) }
                }
            }

            func receive() {
                var taken: [Kernel.Event.Registration.Message] = []
                messages.withLock { swap(&taken, &$0) }
                for message in taken {
                    switch message {
                    case .cancel(let id, let token):
                        watched[id]?.cancel(token: token)

                    case .remove(let id):
                        guard let removed = watched.removeValue(forKey: id) else { continue }
                        loop?.deregister(id, lent: removed.entry.descriptor)
                    }
                }
            }

            func modify<R>(
                _ id: Kernel.Event.ID,
                _ body: (inout Kernel.Event.Actor.Edge) -> R
            ) -> R? {
                guard let edge = edges.index(forKey: id) else { return nil }
                return body(&edges.values[edge])
            }

            func cleanup() {
                guard phase == .running else { return }
                phase = .shuttingDown
                for (_, registration) in registrations {
                    registration.senders.closeAll()
                }
                registrations.removeAll()
                for (_, edge) in edges {
                    edge.end()
                }
                edges.removeAll()
                for (_, entry) in watched {
                    entry.end()
                }
                watched.removeAll()
            }
        }

    #endif
#endif
