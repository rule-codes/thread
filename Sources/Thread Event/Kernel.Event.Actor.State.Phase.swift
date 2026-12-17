import Kernel_Event
#if Event
    #if !os(Windows)
        extension Kernel.Event.Actor.State {

            enum Phase: Sendable {
                case running
                case shuttingDown
            }
        }

    #endif
#endif
