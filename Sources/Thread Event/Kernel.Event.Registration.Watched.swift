#if Event
    import Kernel_Event

    #if !os(Windows)
        import Kernel
        import Synchronization

        extension Kernel.Event.Registration {

            struct Watched {
                let entry: Entry
                private var first: Waiter?
                private var others: [Waiter]
                var latched: Kernel.Event.Interest = []

                init(entry: Entry) {
                    self.entry = entry
                    self.others = []
                }
            }
        }

        extension Kernel.Event.Registration.Watched {

            var waiting: Int { (first == nil ? 0 : 1) + others.count }

            mutating func add(_ waiter: Kernel.Event.Registration.Waiter) {
                if first == nil, others.isEmpty {
                    first = waiter
                } else {
                    others.append(waiter)
                }
            }

            mutating func signal(_ event: Kernel.Event) {
                entry.count.wrappingAdd(1, ordering: .releasing)
                var unclaimed: Kernel.Event.Interest =
                    event.flags.contains(.error) || event.flags.contains(.hangup) ? [.read, .write, .priority] : event.interest
                if let first, first.meets(event) {
                    unclaimed.subtract(first.interest)
                }
                for waiter in others where waiter.meets(event) {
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
                first?.resume(.ended)
                for waiter in others { waiter.resume(.ended) }
            }

            private mutating func resume(
                _ outcome: Kernel.Event.Actor.Edge.Outcome,
                where meets: (Kernel.Event.Registration.Waiter) -> Bool
            ) {
                if let waiter = first, meets(waiter) {
                    first = nil
                    waiter.resume(outcome)
                }
                others.removeAll { waiter in
                    guard meets(waiter) else { return false }
                    waiter.resume(outcome)
                    return true
                }
            }
        }
    #endif
#endif
