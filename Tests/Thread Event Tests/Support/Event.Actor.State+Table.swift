#if Event && Completion
    #if !os(Windows)
        import Kernel_Event
        import Synchronization

        @testable import Thread_Event

        extension Kernel.Event.Actor.State {

            var registrations: [Kernel.Event.ID: Kernel.Event.Actor.Pending] {
                get { table.withLock { $0.registrations } }
                set { table.withLock { $0.registrations = newValue } }
            }

            var edges: [Kernel.Event.ID: Kernel.Event.Actor.Edge] {
                table.withLock { $0.edges }
            }

            var watched: [Kernel.Event.ID: Kernel.Event.Registration.Watched] {
                table.withLock { $0.watched }
            }
        }
    #endif
#endif
