#if Event
    import Kernel_Event

    #if !os(Windows)

        extension Kernel.Event.Actor.Edge {

            enum Direction: Sendable {
                case read
                case write
            }
        }

        extension Kernel.Event.Actor.Edge.Direction {

            init?(_ interest: Kernel.Event.Interest) {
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
