#if (os(macOS) || os(Linux)) && !DEBUG
    import Benchmark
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
            Self.record("Thread.Executor.init(mode:override:thread:)", expected: 20) {
                Benchmark.consume(Thread.Executor())
            }
        }

        @Test
        func `Sharded.init allocates what four executors keep`() {
            Self.record("Thread.Executor.Sharded.init(_:)", expected: 82) {
                Benchmark.consume(Thread.Executor.Sharded(.init(count: 4)))
            }
        }

        @Test
        func `Stealing.init allocates what a pool of four workers keeps`() {
            Self.record("Thread.Executor.Stealing.init(_:)", expected: 130) {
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

        @Test
        func `Worker.start allocates what the worker and its thread keep`() {
            Self.record("Thread.Worker.start(_:)", expected: 4) {
                do {
                    Benchmark.consume(try Thread.Worker.start({ _ in }))
                } catch {
                }
            }
        }
    }
#endif
