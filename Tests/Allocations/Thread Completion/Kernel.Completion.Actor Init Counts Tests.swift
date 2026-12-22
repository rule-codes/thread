#if os(Linux) && !DEBUG
    import Benchmark
    import Testing
    import Thread_Completion

    extension Allocations {
        @Test(.enabled(if: Kernel.IO.Uring.isSupported, "the kernel refuses io_uring"))
        func `Kernel.Completion.Actor.init allocates what the actor and its thread keep`() {
            Self.record("Kernel.Completion.Actor.init(maxCompletionsPerPoll:)", expected: 27) {
                do {
                    Benchmark.consume(try Kernel.Completion.Actor())
                } catch {
                }
            }
        }
    }
#endif
