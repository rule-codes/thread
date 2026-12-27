#if Event
    import Kernel_Event

    #if !os(Windows)

        extension Kernel.Event.Actor {

            struct Pending {
                var senders: Senders = Senders()
                var latched: Kernel.Event.Interest = []
            }
        }

        extension Kernel.Event.Actor.Pending {

            mutating func claim(_ interest: Kernel.Event.Interest) -> Bool {
                guard !latched.isDisjoint(with: interest) else { return false }
                latched.subtract(interest)
                return true
            }

            mutating func signal(_ event: Kernel.Event) {
                latched.formUnion(senders.drain(event: event, for: .read))
                latched.formUnion(senders.drain(event: event, for: .write))
                latched.formUnion(senders.drain(event: event, for: .priority))
                #if os(macOS) || os(iOS) || os(tvOS) || os(watchOS) || os(visionOS)
                    latched.formUnion(senders.drain(event: event, for: .vnode))
                #endif
            }
        }

    #endif
#endif
