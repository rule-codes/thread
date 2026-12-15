#if Event
    #if !os(Windows)

        extension POSIX.Kernel.Event.Actor {

            struct Pending {
                var senders: Senders = Senders()
                var latched: POSIX.Kernel.Event.Interest = []
            }
        }

    #endif
#endif
