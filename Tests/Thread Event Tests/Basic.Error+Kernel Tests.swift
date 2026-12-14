#if Event && Completion
    import Buffer
    import Thread_Event
    import Thread_Completion
    import Kernel
    import Memory
    import Synchronization
    import Testing
    import Thread

    enum `Basic.Error Tests` {}

    extension `Basic.Error Tests` {
        @Suite struct `Test` {
            @Suite struct `Unit` {}
        }
    }

    extension `Basic.Error Tests`.`Test`.Unit {
        @Test
        func `broken pipe kernel errors map to the domain error`() {
            #if os(Windows)
                let read: Windows.Kernel.IO.Read.Error = .platform(.init(code: .Windows.ERROR_BROKEN_PIPE))
                let write: Windows.Kernel.IO.Write.Error = .platform(.init(code: .Windows.ERROR_BROKEN_PIPE))
            #else
                let read: POSIX.Kernel.IO.Read.Error = .platform(.init(code: .EPIPE))
                let write: POSIX.Kernel.IO.Write.Error = .platform(.init(code: .EPIPE))
            #endif

            #expect(Basic.Error(read) == .brokenPipe)
            #expect(Basic.Error(write) == .brokenPipe)
        }
    }
#endif
