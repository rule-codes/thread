#if Event
    #if !os(Windows)
        public import Kernel_Event
        import Kernel

        extension Kernel.Event.Actor {

            public struct Registration: ~Copyable, Sendable {
                public let id: Kernel.Event.ID
            }
        }

        extension Kernel.Event.Actor.Registration: Swift.Equatable {}
        extension Kernel.Event.Actor.Registration: Swift.Hashable {}
    #endif
#endif
