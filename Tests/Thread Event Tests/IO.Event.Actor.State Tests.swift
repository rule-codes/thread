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

        extension Kernel.Event.Actor.State {
            @Suite
            struct `Test` {
                @Suite struct `Unit` {}
            }
        }

        extension Kernel.Event.Actor.State.Test.Unit {

            @Test
            func `a tick of a running state goes on`() {
                let outcome = Thread.Executor.Polling.Outcome(
                    state: Kernel.Event.Actor.State(),
                    poll: { (body: (Span<Kernel.Event>) -> Void) throws(Kernel.Event.Driver.Error) in body(Span()) }
                )
                guard case .continue = outcome else {
                    Issue.record("a running state halted its executor")
                    return
                }
            }

            @Test
            func `a tick after cleanup halts`() {
                let state = Kernel.Event.Actor.State()
                state.cleanup()
                let outcome = Thread.Executor.Polling.Outcome(
                    state: state,
                    poll: { (body: (Span<Kernel.Event>) -> Void) throws(Kernel.Event.Driver.Error) in body(Span()) }
                )
                guard case .halt = outcome else {
                    Issue.record("a state that shut down kept its executor going")
                    return
                }
            }

            @Test
            func `a fatal poll error shuts the state down and halts`() {
                let state = Kernel.Event.Actor.State()
                state.registrations[Kernel.Event.ID(UInt(7))] = Kernel.Event.Actor.Registration()
                let outcome = Thread.Executor.Polling.Outcome(
                    state: state,
                    poll: { (_: (Span<Kernel.Event>) -> Void) throws(Kernel.Event.Driver.Error) in
                        throw .invalidDescriptor
                    }
                )
                guard case .halt = outcome else {
                    Issue.record("a fatal poll error kept the executor going")
                    return
                }
                #expect(state.phase == .shuttingDown)
                #expect(state.registrations.isEmpty)
            }
        }

    #endif
#endif
