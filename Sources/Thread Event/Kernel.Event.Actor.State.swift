#if Event
    import Kernel_Event

    #if !os(Windows)
        import Synchronization

        extension Kernel.Event.Actor {

            final class State: Sendable {

                // SAFETY: a lock, not an actor: the loop's tick is synchronous and cannot await; the tick and the actor's methods run on one thread, so the lock is never waited for.
                let table = Mutex<Table>(Table())

                // SAFETY: a task's cancellation handler runs on any thread and must not wait; it leaves its cancellation here, and the loop's thread takes them at its next tick.
                let cancellations = Mutex<[Kernel.Event.Actor.Edge.Cancellation]>([])

                // SAFETY: a cancelled task and the last release of a registration run on any thread and must not wait; they leave a message here, and the loop's thread takes it at its next tick.
                let messages = Mutex<[Kernel.Event.Registration.Message]>([])

                init() {}
            }
        }

        extension Kernel.Event.Actor.State {

            var phase: Phase { table.withLock { $0.phase } }

            func dispatch(_ events: Span<Kernel.Event>) {
                table.withLock { table in
                    for index in events.indices {
                        table.dispatch(events[index])
                    }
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
                table.withLock { table in
                    messages.withLock { swap(&table.messages, &$0) }
                    table.receive()
                }
            }

            func modify<R: Sendable>(
                _ id: Kernel.Event.ID,
                _ body: (inout Kernel.Event.Actor.Edge) -> R
            ) -> R? {
                table.withLock { Table.modify(&$0.edges, id, body) }
            }

            @discardableResult
            func modify<R: Sendable>(
                watched id: Kernel.Event.ID,
                _ body: (inout Kernel.Event.Registration.Watched) -> R
            ) -> R? {
                table.withLock { Table.modify(&$0.watched, id, body) }
            }

            @discardableResult
            func modify<R: Sendable>(
                pending id: Kernel.Event.ID,
                _ body: (inout Kernel.Event.Actor.Pending) -> R
            ) -> R? {
                table.withLock { Table.modify(&$0.registrations, id, body) }
            }

            func claim(
                _ id: Kernel.Event.ID,
                _ direction: Kernel.Event.Actor.Edge.Direction
            ) throws(Kernel.Event.Failure) -> Bool {
                try table.withLock { table throws(Kernel.Event.Failure) in
                    guard table.phase == .running else { throw .left(.shutdown) }
                    let claimed = Table.modify(&table.edges, id) { edge in
                        (isLatched: edge[direction].claim(), isWaiting: edge[direction].isWaiting)
                    }
                    guard let claimed else { throw .right(.notRegistered) }
                    guard !claimed.isWaiting else { throw .right(.alreadyRegistered) }
                    return claimed.isLatched
                }
            }

            func remove(_ id: Kernel.Event.ID) -> Bool {
                table.withLock { table in
                    guard let edge = table.edges.removeValue(forKey: id) else { return false }
                    edge.end()
                    return true
                }
            }

            func remove(pending id: Kernel.Event.ID) -> Bool {
                table.withLock { table in
                    guard let registration = table.registrations.removeValue(forKey: id) else { return false }
                    registration.senders.closeAll()
                    return true
                }
            }

            func cleanup() {
                table.withLock { $0.cleanup() }
            }
        }

    #endif
#endif
