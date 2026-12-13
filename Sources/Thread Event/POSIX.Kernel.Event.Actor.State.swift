#if Event
    #if !os(Windows)
        extension POSIX.Kernel.Event.Actor {

            enum State: Sendable {
                case running
                case shuttingDown
            }
        }

    #endif
#endif
