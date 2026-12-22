#if Event
    public import Kernel_Event
    #if !os(Windows)
        import Kernel

        extension Kernel.Event.Actor {

            public struct Registration: ~Copyable, Sendable {
                public let id: Kernel.Event.ID
            }
        }

    #endif
#endif

#if (!os(Windows))
    extension Kernel.Event.Actor.Registration: Swift.Equatable {}
#endif
#if (!os(Windows))
    extension Kernel.Event.Actor.Registration: Swift.Hashable {}
#endif
