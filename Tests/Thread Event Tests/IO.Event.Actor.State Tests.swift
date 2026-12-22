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
            func `a tick after cleanup puts the executor at rest`() {
                let state = Kernel.Event.Actor.State()
                state.cleanup()
                let outcome = Thread.Executor.Polling.Outcome(
                    state: state,
                    poll: { (body: (Span<Kernel.Event>) -> Void) throws(Kernel.Event.Driver.Error) in body(Span()) }
                )
                guard case .rest = outcome else {
                    Issue.record("a state that shut down kept its executor polling or ended it")
                    return
                }
            }

            @Test
            func `a fatal poll error shuts the state down and puts the executor at rest`() {
                let state = Kernel.Event.Actor.State()
                state.registrations[Kernel.Event.ID(UInt(7))] = Kernel.Event.Actor.Pending()
                let outcome = Thread.Executor.Polling.Outcome(
                    state: state,
                    poll: { (_: (Span<Kernel.Event>) -> Void) throws(Kernel.Event.Driver.Error) in
                        throw .invalidDescriptor
                    }
                )
                guard case .rest = outcome else {
                    Issue.record("a fatal poll error kept the executor polling or ended it")
                    return
                }
                #expect(state.phase == .shuttingDown)
                #expect(state.registrations.isEmpty)
            }

            @Test
            func `an event with no waiter is kept on its registration`() {
                let state = Kernel.Event.Actor.State()
                let id = Kernel.Event.ID(UInt(7))
                state.registrations[id] = Kernel.Event.Actor.Pending()
                let events = [Kernel.Event(id: id, interest: .read, flags: [])]

                state.dispatch(events.span)

                #expect(state.registrations[id]?.latched == .read)
            }
        }

    #endif
#endif
