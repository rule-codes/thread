#if Event
    #if !os(Windows)
        import Synchronization
        import Thread_Lease

        extension Kernel.Event.Actor {

            // swift-linter:disable:next unchecked sendable without reason
            // REASON: only the polling thread touches it: the loop's tick runs there, and so does every method of the actor, whose executor is that loop.
            final class State: @unchecked Sendable {
                var phase: Phase = .running
                var registrations: [Kernel.Event.ID: Pending] = [:]
                var edges: [Kernel.Event.ID: Edge] = [:]
                var tokens: UInt64 = 0
                var reserve: Kernel.Lease.Reserve?

                // swift-linter:disable:next lock without reason
                // REASON: a task's cancellation handler runs on any thread and must not wait; it leaves its cancellation here, and the loop's thread takes them at its next tick.
                let cancellations = Mutex<[Kernel.Event.Actor.Edge.Cancellation]>([])

                init() {}
            }
        }

        extension Kernel.Event.Actor.State {

            func dispatch(_ events: Span<Kernel.Event>) {
                for index in events.indices {
                    let event = events[index]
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
            }
        }

    #endif
#endif
