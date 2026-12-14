#if Event
    #if !os(Windows)

        extension POSIX.Kernel.Event.Actor.Edge {

            enum Outcome: Sendable {
                case ready
                case cancelled
                case ended
            }
        }

    #endif
#endif
