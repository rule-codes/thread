#if (os(macOS) || os(Linux)) && !DEBUG
    import Benchmark
    import Testing
    import Thread_Event

    extension Allocations {
        @Test
        func `Kernel.Event.Actor.init allocates what the actor and its thread keep`() {
            Self.record("Kernel.Event.Actor.init(maxEventsPerPoll:)", expected: 29) {
                do {
                    Benchmark.consume(try Kernel.Event.Actor())
                } catch {
                }
            }
        }
    }
#endif
