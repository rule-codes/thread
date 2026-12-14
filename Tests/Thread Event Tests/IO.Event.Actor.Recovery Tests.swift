#if Event && Completion
    import Buffer
    import Memory
    import Synchronization
    import Thread
    #if !os(Windows)
        import Kernel
        import Testing

        @testable import Thread_Event
        @testable import Thread_Completion

        extension POSIX.Kernel.Event.Actor.Recovery {
            @Suite
            struct `Test` {
                @Suite struct `Unit` {}
            }
        }

        extension POSIX.Kernel.Event.Actor.Recovery.Test.Unit {

            @Test
            func `EINTR is classified as retry`() {
                let recovery = POSIX.Kernel.Event.Actor.Recovery(
                    for: .platform(.EINTR)
                )
                #expect(recovery == .retry)
            }

            @Test
            func `ENOMEM yields before retry`() {
                let recovery = POSIX.Kernel.Event.Actor.Recovery(
                    for: .platform(.ENOMEM)
                )
                #expect(recovery == .yieldAndRetry)
            }

            @Test
            func `EAGAIN is classified as retry`() {
                let recovery = POSIX.Kernel.Event.Actor.Recovery(
                    for: .platform(.EAGAIN)
                )
                #expect(recovery == .retry)
            }

            @Test
            func `Unknown platform code halts`() {
                let recovery = POSIX.Kernel.Event.Actor.Recovery(
                    for: .platform(.posix(Int32(62)))
                )
                #expect(recovery == .halt)
            }

            @Test
            func `invalidDescriptor halts`() {
                let recovery = POSIX.Kernel.Event.Actor.Recovery(for: .invalidDescriptor)
                #expect(recovery == .halt)
            }

            @Test
            func `notRegistered halts`() {
                let recovery = POSIX.Kernel.Event.Actor.Recovery(for: .notRegistered)
                #expect(recovery == .halt)
            }
        }

    #endif
#endif
