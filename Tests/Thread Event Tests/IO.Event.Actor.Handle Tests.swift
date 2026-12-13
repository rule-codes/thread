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

        extension Kernel.Event.Actor.Handle {
            @Suite
            struct `Test` {
                @Suite struct `Unit` {}
            }
        }

        extension Kernel.Event.Actor.Handle.Test.Unit {

            @Test
            func `a tick before the actor is bound goes on`() {
                let outcome = Thread.Executor.Polling.Outcome(
                    actorHandle: Kernel.Event.Actor.Handle(),
                    poll: { (body: (Span<Kernel.Event>) -> Void) throws(Kernel.Event.Driver.Error) in body(Span()) }
                )
                guard case .continue = outcome else {
                    Issue.record("an unbound handle halted its executor")
                    return
                }
            }

            @Test
            func `a tick after the actor is gone halts`() {
                let handle = Kernel.Event.Actor.Handle()
                do {
                    let actor = Kernel.Event.Actor(source: Kernel.Event.Fake.make(controller: Kernel.Event.Fake.Controller()))
                    handle.bind(actor)
                }
                let outcome = Thread.Executor.Polling.Outcome(
                    actorHandle: handle,
                    poll: { (body: (Span<Kernel.Event>) -> Void) throws(Kernel.Event.Driver.Error) in body(Span()) }
                )
                guard case .halt = outcome else {
                    Issue.record("a handle whose actor is gone kept its executor going")
                    return
                }
            }
        }

    #endif
#endif
