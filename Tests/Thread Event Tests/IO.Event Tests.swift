import Kernel_Event
#if Event && Completion
    import Buffer
    import Kernel
    import Memory
    import Synchronization
    import Thread
    #if !os(Windows)
        import Thread_Event
        import Thread_Completion
        import Testing

        extension Kernel.Event {
            @Suite
            struct `Test` {

            }
        }

    #endif
#endif
