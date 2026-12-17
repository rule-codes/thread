public import Kernel_Event
#if Event
    #if !os(Windows)
        import Kernel

        extension Kernel.Event.Actor {

            public struct Registration: ~Copyable, Sendable {
                public let id: Kernel.Event.ID
            }
        }

    #endif
#endif
