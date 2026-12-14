#if Event
    #if !os(Windows)
        public import Kernel

        extension POSIX.Kernel.Event.Actor {

            public struct Registration: ~Copyable, Sendable {
                public let id: POSIX.Kernel.Event.ID
            }
        }

    #endif
#endif
