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

        extension Kernel.Completion.Actor.Handle {
            @Suite
            struct `Test` {
                @Suite struct `Unit` {}
            }
        }

        extension Kernel.Completion.Actor.Handle.Test.Unit {

            @Test
            func `a tick before the actor is bound goes on`() {
                let outcome = Thread.Executor.Completion.Outcome(
                    actorHandle: Kernel.Completion.Actor.Handle(),
                    poll: { (body: (Span<Kernel.Completion.Event>) -> Void) throws(Kernel.Completion.Error) in body(Span()) }
                )
                guard case .continue = outcome else {
                    Issue.record("an unbound handle halted its executor")
                    return
                }
            }
        }

    #endif
#endif
