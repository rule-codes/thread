#if !(os(macOS) || os(iOS) || os(tvOS) || os(watchOS) || os(visionOS))
    @_spi(ExperimentalCustomExecutors) import _Concurrency
    import Standard_Library_Extensions_Test_Support
    import Testing
    import Thread

    @_spi(ExperimentalCustomExecutors) import Thread_Factory

    enum `Thread.Executor.Factory Tests` {}

    extension `Thread.Executor.Factory Tests` {

        @Suite(.hang, .bug("https://github.com/rule-codes/Issues/issues/428"))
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

            @Test
            func `after install the main actor runs through Main, and a task and its sleep on a Stealing worker`() async {
                await #expect(processExitsWith: .success) {
                    Thread.Executor.Factory.install()
                    let main = Thread.Executor.Main.shared
                    precondition(MainActor.executor as AnyObject === main)
                    let checks = Task { @MainActor in
                        precondition(main.isIsolatingCurrentContext() == true)
                        let (isOnWorker, sleeps) = await Self.sleep()
                        precondition(isOnWorker)
                        precondition(sleeps == 1)
                        main.stop()
                    }
                    Self.run(main)
                    await checks.value
                }
            }

            static func run(_ main: Thread.Executor.Main) { Thread.Executor.Test.drive { try main.run() } }

            @concurrent
            static func sleep() async -> (isOnWorker: Bool, sleeps: Int) {
                let stealing = Thread.Executor.Factory.stealing
                let isOnWorker = stealing.isIsolatingCurrentContext() == true
                let before = stealing.timed.jobs
                do {
                    try await Task.sleep(for: .milliseconds(1))
                } catch {
                    return (isOnWorker, 0)
                }
                return (isOnWorker, stealing.timed.jobs - before)
            }
        }
    }
#endif
