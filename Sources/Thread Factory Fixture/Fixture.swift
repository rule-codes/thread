@main
enum Fixture {}

#if !(os(macOS) || os(iOS) || os(tvOS) || os(watchOS) || os(visionOS))
    @_spi(ExperimentalCustomExecutors) import _Concurrency
    import Thread
    import Thread_Factory
    import Kernel_Thread

    extension Fixture {

        static func main() {
            Thread.Executor.Factory.install()
            let main = Thread.Executor.Main.shared
            precondition(MainActor.executor as AnyObject === main, "the main actor's executor is not Thread.Executor.Main")
            precondition(
                Task.defaultExecutor as AnyObject === Thread.Executor.Factory.stealing,
                "the default executor is not the factory's Stealing"
            )
            let run = Task { @MainActor in
                await check(main)
                main.stop()
            }
            main.run()
            run.cancel()
        }

        @MainActor
        static func check(_ main: Thread.Executor.Main) async {
            precondition(main.isIsolatingCurrentContext() == true, "the main actor does not run through Main")
            print("main actor: on the main thread through Thread.Executor.Main")
            let isOnWorker = await isOnWorker()
            precondition(isOnWorker, "a Task does not run on a Stealing worker")
            print("Task: on a Thread.Executor.Stealing worker of \(Int(Thread.Executor.Factory.stealing.count))")
            let (before, after) = await sleep(on: ContinuousClock())
            precondition(after > before, "the sleep was not served by Stealing's schedules")
            print("sleep: served by Thread.Executor.Stealing's schedules")
        }

        @concurrent
        static func isOnWorker() async -> Bool {
            Thread.Executor.Factory.stealing.isIsolatingCurrentContext() == true
        }

        @concurrent
        static func sleep(on clock: some Swift.Clock<Swift.Duration>) async -> (before: Int, after: Int) {
            let before = Thread.Executor.Factory.stealing.timed.jobs
            do {
                try await clock.sleep(for: .milliseconds(10))
            } catch {
                preconditionFailure("the sleep was cancelled")
            }
            return (before, Thread.Executor.Factory.stealing.timed.jobs)
        }
    }
#else
    extension Fixture {

        static func main() {}
    }
#endif
