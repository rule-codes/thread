#if Event
    import Kernel_Event

    #if !os(Windows)
        import Thread

        extension Kernel.Event.Actor.State {

            struct Table: ~Copyable {
                var phase: Phase = .running
                var registrations: [Kernel.Event.ID: Kernel.Event.Actor.Pending] = [:]
                var edges: [Kernel.Event.ID: Kernel.Event.Actor.Edge] = [:]
                var watched: [Kernel.Event.ID: Kernel.Event.Registration.Watched] = [:]
                var messages: [Kernel.Event.Registration.Message] = []
                weak var polling: Thread.Executor.Polling?
            }
        }

        extension Kernel.Event.Actor.State.Table {

            @discardableResult
            static func modify<Value, R>(
                _ values: inout [Kernel.Event.ID: Value],
                _ id: Kernel.Event.ID,
                _ body: (inout Value) -> R
            ) -> R? {
                guard let index = values.index(forKey: id) else { return nil }
                return body(&values.values[index])
            }

            mutating func dispatch(_ event: Kernel.Event) {
                if Self.modify(&watched, event.id, { $0.signal(event) }) != nil { return }
                if Self.modify(&edges, event.id, { $0.signal(event) }) != nil { return }
                Self.modify(&registrations, event.id) { $0.signal(event) }
            }

            mutating func receive() {
                for message in messages {
                    switch message {
                    case .cancel(let id, let token):
                        Self.modify(&watched, id) { $0.cancel(token: token) }

                    case .end(let id):
                        Self.modify(&watched, id) { $0.cancel() }

                    case .remove(let id):
                        guard let removed = watched.removeValue(forKey: id) else { continue }
                        polling?.loop.deregister(id, lent: removed.entry.descriptor)
                    }
                }
                messages.removeAll(keepingCapacity: true)
            }

            mutating func cleanup() {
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
