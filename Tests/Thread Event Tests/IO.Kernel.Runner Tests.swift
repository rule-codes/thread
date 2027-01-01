#if Event && Completion
    import Buffer
    import Thread_Event
    import Thread_Completion
    import Kernel
    import Memory
    import Synchronization
    import Standard_Library_Extensions_Test_Support
    import Testing
    import Thread

    @Suite
    private struct `Runner Tests` {
        @Suite struct `Unit` {}
        @Suite struct `Edge Case` {}
        @Suite struct `Integration` {}
        @Suite(.serialized) struct `Performance` {}
    }

    private actor Counter {
        var value: Int = 0
    }

    extension Counter {
        func increment() { value += 1 }
    }

    private actor Backend {}

    extension `Runner Tests`.Unit {

        @Test(.hang)
        func `Runner stores the backend actor and the shutdown closure`() async {
            let counter = Counter()
            let backend = Backend()
            let runner = IO<Int>.Runner(
                actor: backend,
                shutdown: {
                    await counter.increment()
                }
            )

            #expect(runner.actor === backend)
            await runner.shutdown()
            await #expect(counter.value == 1)
        }

        @Test
        func `runner retains its backend actor`() {
            weak var retained: Backend?
            var runner: IO<Int>.Runner?
            do {
                let backend = Backend()
                retained = backend
                runner = .init(actor: backend, shutdown: {})
            }

            #expect(retained != nil)
            #expect(runner != nil)
            runner = nil
            #expect(retained == nil)
        }

        @Test(.hang)
        func `each shutdown call reaches the supplied implementation`() async {
            let counter = Counter()
            let runner = IO<Int>.Runner(
                actor: Backend(),
                shutdown: { await counter.increment() }
            )
            await runner.shutdown()
            await runner.shutdown()
            await #expect(counter.value == 2)
        }
    }
#endif
