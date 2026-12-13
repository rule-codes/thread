#if Event && Completion
    import Buffer
    import Thread_Event
    import Thread_Completion
    import Kernel
    import Memory
    import Synchronization
    import Thread
    extension Basic {

        enum Error: Swift.Error, Equatable {

            case brokenPipe

            case timeout

            case cancelled

            case shutdown

            case platform(Error::Error.Code)
        }
    }
#endif
