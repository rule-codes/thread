#if Event
    #if !os(Windows)
        extension POSIX.Kernel.Event.Actor.Handle {

            struct Binding {
                weak var actor: POSIX.Kernel.Event.Actor?
            }
        }

    #endif
#endif
