#if Event
    import Kernel_Event

    #if !os(Windows)

        extension Kernel.Event.Actor.Edge {

            struct Cancellation: Sendable {
                let id: Kernel.Event.ID
                let direction: Direction
                let token: UInt64
            }
        }

    #endif
#endif
