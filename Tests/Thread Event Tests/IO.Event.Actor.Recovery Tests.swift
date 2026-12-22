#if Event && Completion
    import Kernel_Event
    import Buffer
    import Memory
    import Synchronization
    import Thread
    #if !os(Windows)
        import Kernel
        import Testing

        @testable import Thread_Event
        @testable import Thread_Completion

        extension Kernel.Event.Actor.Recovery {
            @Suite
            struct `Test` {
                @Suite struct `Unit` {}
            }
        }

        extension Kernel.Event.Actor.Recovery.Test.Unit {

            @Test
            func `EINTR is classified as retry`() {
                let recovery = Kernel.Event.Actor.Recovery(
                    for: .platform(.EINTR)
                )
                #expect(recovery == .retry)
            }

            @Test
            func `ENOMEM yields before retry`() {
                let recovery = Kernel.Event.Actor.Recovery(
                    for: .platform(.ENOMEM)
                )
                #expect(recovery == .yieldAndRetry)
            }

            @Test
            func `EAGAIN is classified as retry`() {
                let recovery = Kernel.Event.Actor.Recovery(
                    for: .platform(.EAGAIN)
                )
                #expect(recovery == .retry)
            }

            @Test
            func `Unknown platform code halts`() {
                let recovery = Kernel.Event.Actor.Recovery(
                    for: .platform(.posix(Int32(62)))
                )
                #expect(recovery == .halt)
            }

            @Test
            func `invalidDescriptor halts`() {
                let recovery = Kernel.Event.Actor.Recovery(for: .invalidDescriptor)
                #expect(recovery == .halt)
            }

            @Test
            func `notRegistered halts`() {
                let recovery = Kernel.Event.Actor.Recovery(for: .notRegistered)
                #expect(recovery == .halt)
            }
        }

    #endif
#endif
