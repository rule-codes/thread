#if Event && Completion
    import Buffer
    import Memory
    import Synchronization
    import Thread
    #if !os(Windows)
        import Kernel
        import Kernel_Completion
        import Testing

        @testable import Thread_Event
        @testable import Thread_Completion

        extension POSIX.Kernel.Completion.Actor.State {
            @Suite
            struct `Test` {
                @Suite struct `Unit` {}
            }
        }

        extension POSIX.Kernel.Completion.Actor.State.Test.Unit {

            @Test
            func `a tick goes on`() {
                let outcome = Thread.Executor.Completion.Outcome(
                    state: POSIX.Kernel.Completion.Actor.State(),
                    poll: { (body: (Span<POSIX.Kernel.Completion.Event>) -> Void) throws(POSIX.Kernel.Completion.Error) in body(Span()) }
                )
                guard case .continue = outcome else {
                    Issue.record("a tick halted its executor")
                    return
                }
            }

            @Test
            func `tokens count up from one`() {
                let state = POSIX.Kernel.Completion.Actor.State()
                #expect(state.token() == POSIX.Kernel.Completion.Token(1))
                #expect(state.token() == POSIX.Kernel.Completion.Token(2))
            }
        }

    #endif
#endif
