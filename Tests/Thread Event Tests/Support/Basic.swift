#if Event && Completion
    import Buffer
    import Thread_Event
    import Thread_Completion
    import Kernel
    import Kernel_Event
    import Memory
    import Synchronization
    import Thread

    enum Basic {}

    extension Basic {
        #if os(Windows)
            typealias Interest = Kernel.Descriptor.Interest
        #else
            typealias Interest = Kernel.Event.Interest
        #endif
    }
#endif
