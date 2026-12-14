#if Event && Completion
    import Buffer
    import Thread_Event
    import Thread_Completion
    import Kernel
    import Memory
    import Synchronization
    import Thread

    extension Basic.Error {

        package init(_ error: POSIX.Kernel.IO.Read.Error) {
            let brokenPipe: Error::Error.Code
            #if os(Windows)
                brokenPipe = .Windows.ERROR_BROKEN_PIPE
            #else
                brokenPipe = .EPIPE
            #endif
            self = error.code == brokenPipe ? .brokenPipe : .platform(error.code)
        }
    }

    extension Basic.Error {

        package init(_ error: POSIX.Kernel.IO.Write.Error) {
            let brokenPipe: Error::Error.Code
            #if os(Windows)
                brokenPipe = .Windows.ERROR_BROKEN_PIPE
            #else
                brokenPipe = .EPIPE
            #endif
            self = error.code == brokenPipe ? .brokenPipe : .platform(error.code)
        }
    }
#endif
