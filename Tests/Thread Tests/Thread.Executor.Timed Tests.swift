import Kernel_Completion
import Kernel_Event
import Kernel_Test_Support
import Kernel_Thread
import Testing

@testable import Thread

enum `Thread.Executor.Timed Tests` {}

extension `Thread.Executor.Timed Tests` {

    private actor Owner {
        nonisolated let executor: Thread.Executor

        init(_ executor: Thread.Executor) {
            self.executor = executor
        }

        nonisolated var unownedExecutor: UnownedSerialExecutor {
            unsafe executor.asUnownedSerialExecutor()
        }

        func run() async -> Duration {
            let executor = self.executor
            let start = ContinuousClock.now
            return await withCheckedContinuation { (done: CheckedContinuation<Duration, Never>) in
                let hand = Thread.Executor.Test.Hand(then: executor) { job in
                    precondition(executor.isIsolatingCurrentContext() == true, "the timed enqueue is on the loop's own thread")
                    executor.enqueue(ExecutorJob(job), after: .milliseconds(100), clock: ContinuousClock())
                }
                Task(executorPreference: hand) { @concurrent in
                    done.resume(returning: ContinuousClock.now - start)
                }
            }
        }
    }

    @Suite(.timeLimit(.minutes(1)))
    struct Test {

        @Test
        func `Thread.Executor runs no timed job before its deadline, and two whose tolerances overlap in one wake`() async {
            let executor = Thread.Executor()
            defer { executor.shutdown() }
            let ran = await Thread.Executor.Test.Timed.run(on: executor) { job, delay, tolerance in
                executor.enqueue(ExecutorJob(job), after: delay, tolerance: tolerance, clock: ContinuousClock())
            }
            #expect(Thread.Executor.Test.Timed.onTime(ran), "ran at \(ran)")
            #expect(executor.timed.jobs == 2)
            #expect(executor.timed.wakes == 1)
        }

        @Test
        func `Thread.Executor holds a timed job enqueued on its own thread, and an instant on the suspending clock`() async {
            let executor = Thread.Executor()
            defer { executor.shutdown() }
            let own = await Owner(executor).run()
            #expect(own >= .milliseconds(100), "ran at \(own)")
            let suspending = await Thread.Executor.Test.Timed.run(on: executor) { job, delay, tolerance in
                let clock = SuspendingClock()
                executor.enqueue(ExecutorJob(job), at: clock.now.advanced(by: delay), tolerance: tolerance, clock: clock)
            }
            #expect(Thread.Executor.Test.Timed.onTime(suspending), "ran at \(suspending)")
            #expect(executor.timed.jobs == 3)
            #expect(executor.timed.wakes == 2)
        }

        @Test
        func `Thread.Executor runs a timed job that is not due when it shuts down, at once`() async {
            let executor = Thread.Executor()
            let other = Thread.Executor()
            defer { other.shutdown() }
            let ran = Kernel.Thread.Test.Box(false)
            let hand = Thread.Executor.Test.Hand(then: other) { job in
                executor.enqueue(ExecutorJob(job), after: .seconds(30), clock: ContinuousClock())
            }
            let task = Task(executorPreference: hand) { ran.withLock { $0 = true } }
            executor.shutdown()
            await task.value
            #expect(ran.withLock { $0 })
        }

        @Test
        func `Stealing runs no timed job before its deadline, and two whose tolerances overlap in one wake of a worker`() async {
            let pool = Thread.Executor.Stealing(.init(count: 4))
            defer { pool.shutdown() }
            let ran = await Thread.Executor.Test.Timed.run(on: pool) { job, delay, tolerance in
                pool.enqueue(ExecutorJob(job), after: delay, tolerance: tolerance, clock: ContinuousClock())
            }
            #expect(Thread.Executor.Test.Timed.onTime(ran), "ran at \(ran)")
            #expect(pool.timed.jobs == 2)

            let single = Thread.Executor.Stealing(.init(count: 1))
            defer { single.shutdown() }
            let alone = await Thread.Executor.Test.Timed.run(on: single) { job, delay, tolerance in
                single.enqueue(ExecutorJob(job), after: delay, tolerance: tolerance, clock: ContinuousClock())
            }
            #expect(Thread.Executor.Test.Timed.onTime(alone), "ran at \(alone)")
            #expect(single.timed.jobs == 2)
            #expect(single.timed.wakes == 1)
        }

        @Test
        func `Cooperative runs no timed job before its deadline, and two whose tolerances overlap in one wake`() async throws {
            let cooperative = Thread.Executor.Cooperative()
            let running = try Kernel.Thread.spawn { cooperative.run() }
            let ran = await Thread.Executor.Test.Timed.run(on: cooperative) { job, delay, tolerance in
                cooperative.enqueue(ExecutorJob(job), after: delay, tolerance: tolerance, clock: ContinuousClock())
            }
            cooperative.stop()
            try running.join()
            #expect(Thread.Executor.Test.Timed.onTime(ran), "ran at \(ran)")
            #expect(cooperative.timed.jobs == 2)
            #expect(cooperative.timed.wakes == 1)
        }

        #if !(os(macOS) || os(iOS) || os(tvOS) || os(watchOS) || os(visionOS))
            @Test
            func `Main.shared runs no timed job before its deadline, and two whose tolerances overlap in one wake`() async {
                await Thread.Executor.Test.Turn.exit.take()
                defer { Thread.Executor.Test.Turn.exit.give() }

                await #expect(processExitsWith: .success) {
                    let main = Thread.Executor.Main.shared
                    let running = try Kernel.Thread.spawn { main.run() }
                    let ran = await Thread.Executor.Test.Timed.run(on: main) { job, delay, tolerance in
                        main.enqueue(ExecutorJob(job), after: delay, tolerance: tolerance, clock: ContinuousClock())
                    }
                    main.stop()
                    try running.join()
                    precondition(Thread.Executor.Test.Timed.onTime(ran), "ran at \(ran)")
                    precondition(main.timed.jobs == 2 && main.timed.wakes == 1, "wakes \(main.timed.wakes)")
                }
            }
        #endif

        #if !os(Windows)
            @Test
            func `Polling runs no timed job before its deadline, and two whose tolerances overlap in one wake`() async throws {
                let executor = Thread.Executor.Polling(source: try Kernel.Event.Source.platform()) { events in
                    do { try events { _ in } } catch {}
                    return .continue
                }
                defer { executor.shutdown() }
                let ran = await Thread.Executor.Test.Timed.run(on: executor) { job, delay, tolerance in
                    executor.enqueue(ExecutorJob(job), after: delay, tolerance: tolerance, clock: ContinuousClock())
                }
                #expect(Thread.Executor.Test.Timed.onTime(ran), "ran at \(ran)")
                #expect(executor.timed.jobs == 2)
                #expect(executor.timed.wakes == 1)

                let suspending = await Thread.Executor.Test.Timed.run(on: executor) { job, delay, tolerance in
                    executor.enqueue(ExecutorJob(job), after: delay, tolerance: tolerance, clock: SuspendingClock())
                }
                #expect(Thread.Executor.Test.Timed.onTime(suspending), "ran at \(suspending)")
                #expect(executor.timed.wakes == 2)
            }

            @Test
            func `Completion runs no timed job before its deadline, and two whose tolerances overlap in one wake`() async {
                let kernel: Kernel.Completion
                do {
                    kernel = try Kernel.Completion.platform()
                } catch {
                    kernel = Thread.Executor.Completion.Test.timedKernel()
                }
                let executor = Thread.Executor.Completion(kernel: kernel) { events in
                    do { try events { _ in } } catch {}
                    return .continue
                }
                defer { executor.shutdown() }
                let ran = await Thread.Executor.Test.Timed.run(on: executor) { job, delay, tolerance in
                    executor.enqueue(ExecutorJob(job), after: delay, tolerance: tolerance, clock: ContinuousClock())
                }
                #expect(Thread.Executor.Test.Timed.onTime(ran), "ran at \(ran)")
                #expect(executor.timed.jobs == 2)
                #expect(executor.timed.wakes == 1)
            }
        #endif
    }
}
