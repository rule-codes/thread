#if !(os(macOS) || os(iOS) || os(tvOS) || os(watchOS) || os(visionOS))
    @_spi(ExperimentalCustomExecutors) import _Concurrency
    import Testing
    import Thread

    @_spi(ExperimentalCustomExecutors) import Thread_Factory

    enum `Thread.Executor.Factory Tests` {}

    extension `Thread.Executor.Factory Tests` {

        @Suite(.timeLimit(.minutes(1)))
        struct Test {

            @Test
            func `the factory gives Main.shared to the main actor and its Stealing pool to tasks`() {
                #expect(Thread.Executor.Factory.mainExecutor as AnyObject === Thread.Executor.Main.shared)
                #expect(Thread.Executor.Factory.defaultExecutor as AnyObject === Thread.Executor.Factory.stealing)
            }

            @Test
            func `install makes the factory's executors the ones of the process`() async {
                await #expect(processExitsWith: .success) {
                    Thread.Executor.Factory.install()
                    precondition(Task.defaultExecutor as AnyObject === Thread.Executor.Factory.stealing)
                }
            }
        }
    }
#endif
