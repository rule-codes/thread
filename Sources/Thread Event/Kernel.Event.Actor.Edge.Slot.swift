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
                guard let waiter = unsafe waiter else {
                    latched = true
                    return
                }
                unsafe self.waiter = nil
                unsafe waiter.resume(returning: .ready)
            }

            mutating func cancel(token: UInt64) {
                guard token == self.token, let waiter = unsafe waiter else { return }
                unsafe self.waiter = nil
                unsafe waiter.resume(returning: .cancelled)
            }

            consuming func end() {
                unsafe waiter?.resume(returning: .ended)
            }
        }

    #endif
#endif
