#if Event
    #if !os(Windows)
        extension POSIX.Kernel.Event.Actor.State {

            enum Phase: Sendable {
                case running
                case shuttingDown
            }
        }

    #endif
#endif
