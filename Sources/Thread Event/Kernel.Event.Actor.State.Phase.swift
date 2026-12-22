#if Event
    import Kernel_Event

    #if !os(Windows)
        extension Kernel.Event.Actor.State {

            enum Phase: Sendable {
                case running
                case shuttingDown
            }
        }

    #endif
#endif
