#if Event
    import Kernel_Event

    #if !os(Windows)

        extension Kernel.Event.Actor {

            struct Edge {
                var read = Slot()
                var write = Slot()
            }
        }

        extension Kernel.Event.Actor.Edge {

            subscript(direction: Direction) -> Slot {
                get {
                    switch direction {
                    case .read: read
                    case .write: write
                    }
                }
                set {
                    switch direction {
                    case .read: read = newValue
                    case .write: write = newValue
                    }
                }
            }

            mutating func signal(_ event: Kernel.Event) {
                let both = event.flags.contains(.error) || event.flags.contains(.hangup)
                if both || event.interest.contains(.read) { read.signal() }
                if both || event.interest.contains(.write) { write.signal() }
            }

            consuming func end() {
                read.end()
                write.end()
            }
        }

    #endif
#endif
