#if Completion
    #if !os(Windows)
        extension POSIX.Kernel.Completion.Actor.Handle {

            struct Binding {
                weak var actor: POSIX.Kernel.Completion.Actor?
            }
        }

    #endif
#endif
