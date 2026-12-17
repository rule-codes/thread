import Kernel_Event
#if Event
    #if !os(Windows)

        extension Kernel.Event.Actor {

            struct Pending {
                var senders: Senders = Senders()
                var latched: Kernel.Event.Interest = []
            }
        }

    #endif
#endif
