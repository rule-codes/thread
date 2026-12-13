#if Event
    #if !os(Windows)

        extension POSIX.Kernel.Event.Actor {

            struct Registration {
                var senders: Senders = Senders()
            }
        }

    #endif
#endif
