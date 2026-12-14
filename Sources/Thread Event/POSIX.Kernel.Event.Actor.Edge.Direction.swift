#if Event
    #if !os(Windows)

        extension POSIX.Kernel.Event.Actor.Edge {

            enum Direction: Sendable {
                case read
                case write
            }
        }

        extension POSIX.Kernel.Event.Actor.Edge.Direction {

            init?(_ interest: POSIX.Kernel.Event.Interest) {
                if interest == .read {
                    self = .read
                } else if interest == .write {
                    self = .write
                } else {
                    return nil
                }
            }
        }

    #endif
#endif
