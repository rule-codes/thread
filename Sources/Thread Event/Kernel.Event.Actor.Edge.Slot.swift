#if Event
    import Kernel_Event

    #if !os(Windows)

        extension Kernel.Event.Actor.Edge {

            // SAFETY: only the loop's thread touches a slot, and a waiter is resumed once: taken out of the slot before it is resumed.
            @safe
            struct Slot {
                var latched = false
                var waiter: UnsafeContinuation<Outcome, Never>?
                var token: UInt64 = 0
            }
        }

        extension Kernel.Event.Actor.Edge.Slot {

            var isWaiting: Bool { unsafe waiter != nil }

            mutating func signal() {
                if !resume(.ready) { latched = true }
            }

            mutating func claim() -> Bool {
                guard latched else { return false }
                latched = false
                return true
            }

            mutating func cancel(token: UInt64) {
                guard token == self.token else { return }
                _ = resume(.cancelled)
            }

            consuming func end() {
                _ = resume(.ended)
            }

            private mutating func resume(_ outcome: Kernel.Event.Actor.Edge.Outcome) -> Bool {
                guard let waiter = unsafe waiter.take() else { return false }
                unsafe waiter.resume(returning: outcome)
                return true
            }
        }

    #endif
#endif
