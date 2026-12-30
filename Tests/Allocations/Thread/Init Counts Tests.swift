#if (os(macOS) || os(Linux)) && !DEBUG
    import Benchmark
    import Kernel_Completion
    import Kernel_Event
    import Testing
    import Thread

    extension Allocations {
        @Test
        func `Condvar.init allocates what the condition variable keeps`() {
            Self.record("Thread.Executor.Wait.Condvar.init()", expected: 3) {
                Benchmark.consume(Thread.Executor.Wait.Condvar())
            }
        }

        @Test
        func `Gate.init allocates what the gate keeps`() {
            Self.record("Thread.Gate.init()", expected: 3) {
                Benchmark.consume(Thread.Gate())
            }
        }

        @Test
        func `Cooperative.init allocates what the executor keeps`() {
            Self.record("Thread.Executor.Cooperative.init()", expected: 12) {
                Benchmark.consume(Thread.Executor.Cooperative())
            }
        }

        @Test
        func `Executor.init allocates what the executor and its thread keep`() {
            Self.record("Thread.Executor.init(mode:override:thread:)", expected: 21) {
                Benchmark.consume(Thread.Executor())
            }
        }

        @Test
        func `Sharded.init allocates what four executors keep`() {
            Self.record("Thread.Executor.Sharded.init(_:)", expected: 83) {
                Benchmark.consume(Thread.Executor.Sharded(.init(count: 4)))
            }
        }

        @Test
        func `Stealing.init allocates what a pool of four workers keeps`() {
            Self.record("Thread.Executor.Stealing.init(_:)", expected: 131) {
                Benchmark.consume(Thread.Executor.Stealing(.init(count: 4)))
            }
        }

        @Test
        func `Pool.Options.init allocates what its erased clock keeps`() {
            Self.record("Thread.Pool.Options.init(workers:admitted:queued:clock:thread:)", expected: 3) {
                Benchmark.consume(Thread.Pool.Options())
            }
        }

        @Test
        func `Pool.init allocates what a pool of four workers keeps`() {
            let options = Thread.Pool.Options(workers: 4)
            Self.record("Thread.Pool.init(_:)", expected: 91) {
                Benchmark.consume(Thread.Pool(options))
            }
        }

        #if !os(Windows)
            @Test
            func `Polling.init allocates what the executor, its thread and its source keep`() {
                Self.record("Thread.Executor.Polling.init(source:maxEventsPerPoll:override:thread:tick:)", expected: 0) {
                    let source = Kernel.Event.Source(
                        driver: Kernel.Event.Driver(
                            add: { _, _, _, _ in },
                            modify: { _, _, _, _, _ in },
                            remove: { _, _, _ in },
                            arm: { _, _, _ in },
                            poll: { _, _ in 0 },
                            close: {}
                        ),
                        wakeup: Kernel.Wakeup.Channel(signal: {})
                    )
                    let executor = Thread.Executor.Polling(source: source) { _ in .continue }
                    executor.shutdown()
                }
            }

            @Test
            func `Completion.init allocates what the executor, its thread and its kernel keep`() {
                Self.record("Thread.Executor.Completion.init(kernel:maxCompletionsPerPoll:thread:tick:)", expected: 0) {
                    let kernel = Kernel.Completion(
                        driver: Kernel.Completion.Driver(
                            submit: { _, _ in },
                            flush: { .zero },
                            drain: { _ in .zero },
                            wait: { _, _ in .wakeup },
                            close: {}
                        ),
                        wakeup: Kernel.Wakeup.Channel(signal: {}),
                        notification: nil,
                        capabilities: .init()
                    )
                    let executor = Thread.Executor.Completion(kernel: kernel) { _ in .continue }
                    executor.shutdown()
                }
            }
        #endif
    }
#endif
