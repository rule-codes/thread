#if Event
    import Kernel_Event

    #if !os(Windows)

        extension Kernel.Event.Actor.Edge {

            enum Outcome: Sendable {
                case ready
                case cancelled
                case ended
            }
        }

    #endif
#endif
