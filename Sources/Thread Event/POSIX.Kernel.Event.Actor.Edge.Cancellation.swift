#if Event
    #if !os(Windows)

        extension POSIX.Kernel.Event.Actor.Edge {

            struct Cancellation: Sendable {
                let id: POSIX.Kernel.Event.ID
                let direction: Direction
                let token: UInt64
            }
        }

    #endif
#endif
