#if Event
    #if !os(Windows)

        extension POSIX.Kernel.Event.Actor {

            struct Pending {
                var senders: Senders = Senders()
            }
        }

    #endif
#endif
