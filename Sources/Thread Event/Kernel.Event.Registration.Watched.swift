#if Event
    import Kernel_Event

    #if !os(Windows)
        import Kernel
        import Synchronization

        extension Kernel.Event.Registration {

            struct Watched {
                let entry: Entry
                var waiters: [Waiter] = []
                var latched: Kernel.Event.Interest = []
            }
        }

        extension Kernel.Event.Registration.Watched {

            mutating func signal(_ event: Kernel.Event) {
                entry.count.add(1, ordering: .releasing)
                var unclaimed: Kernel.Event.Interest =
                    event.flags.contains(.error) || event.flags.contains(.hangup) ? [.read, .write, .priority] : event.interest
                for waiter in waiters where waiter.meets(event) {
                    unclaimed.subtract(waiter.interest)
                }
                latched.formUnion(unclaimed)
                resume(.ready) { $0.meets(event) }
            }

            mutating func claim(_ interest: Kernel.Event.Interest) -> Bool {
                guard !latched.isDisjoint(with: interest) else { return false }
                latched.subtract(interest)
                return true
            }

            mutating func cancel(token: UInt64) {
                resume(.cancelled) { $0.token == token }
            }

            mutating func cancel() {
                resume(.cancelled) { _ in true }
            }

            consuming func end() {
                for waiter in waiters { waiter.resume(.ended) }
            }

            private mutating func resume(
                _ outcome: Kernel.Event.Actor.Edge.Outcome,
                where meets: (Kernel.Event.Registration.Waiter) -> Bool
            ) {
                waiters.removeAll { waiter in
                    guard meets(waiter) else { return false }
                    waiter.resume(outcome)
                    return true
                }
            }
        }
    #endif
#endif
