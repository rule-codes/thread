#if Event
    #if !os(Windows)

        extension POSIX.Kernel.Event.Actor {

            // swift-linter:disable:next unchecked sendable without reason
            // REASON: only the polling thread touches it: the loop's tick runs there, and so does every method of the actor, whose executor is that loop.
            final class State: @unchecked Sendable {
                var phase: Phase = .running
                var registrations: [POSIX.Kernel.Event.ID: Registration] = [:]

                init() {}
            }
        }

        extension POSIX.Kernel.Event.Actor.State {

            func dispatch(_ events: Span<POSIX.Kernel.Event>) {
                for index in events.indices {
                    let event = events[index]
                    guard var registration = registrations[event.id] else { continue }
                    registration.senders.drain(event: event, for: .read)
                    registration.senders.drain(event: event, for: .write)
                    registration.senders.drain(event: event, for: .priority)
                    if !POSIX.Kernel.Event.Actor.Registration.Senders.changes.isEmpty {
                        registration.senders.drain(
                            event: event,
                            for: POSIX.Kernel.Event.Actor.Registration.Senders.changes
                        )
                    }
                    registrations[event.id] = registration
                }
            }

            func cleanup() {
                guard phase == .running else { return }
                phase = .shuttingDown
                for (_, registration) in registrations {
                    registration.senders.closeAll()
                }
                registrations.removeAll()
            }
        }

    #endif
#endif
