#if Event
    import Kernel_Event

    #if !os(Windows)
        import Kernel

        extension Kernel.Event.Registration {

            // SAFETY: only the loop's thread touches a waiter, and it resumes a waiter once: it takes the waiter out of the list first.
            @safe
            struct Waiter {
                let interest: Kernel.Event.Interest
                let token: UInt64
                let continuation: UnsafeContinuation<Kernel.Event.Actor.Edge.Outcome, Never>
            }
        }

        extension Kernel.Event.Registration.Waiter {

            func resume(_ outcome: Kernel.Event.Actor.Edge.Outcome) {
                unsafe continuation.resume(returning: outcome)
            }
        }

        extension Kernel.Event.Registration.Waiter {

            func meets(_ event: Kernel.Event) -> Bool {
                event.flags.contains(.error) || event.flags.contains(.hangup) || !event.interest.isDisjoint(with: interest)
            }
        }
    #endif
#endif
