import Kernel_Completion
import Kernel_Event
import Kernel_Test_Support
import Kernel_Thread
import Testing
@_spi(ExperimentalCustomExecutors) import _Concurrency

@_spi(ExperimentalCustomExecutors) @testable import Thread

enum `Thread.Executor.Requirements Tests` {}

extension `Thread.Executor.Requirements Tests` {

    static func runsAt(
        on target: any _Concurrency::Executor,
        _ enqueue: @escaping @Sendable (UnownedJob, ContinuousClock.Instant) -> Void
    ) async -> Duration {
        let start = ContinuousClock.now
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            let hand = Thread.Executor.Test.Hand(then: target) { job in
                enqueue(job, start.advanced(by: .milliseconds(50)))
            }
            Task(executorPreference: hand) { done.resume() }
        }
        return ContinuousClock.now - start
    }

    actor Owner {
        nonisolated private let executor: any SerialExecutor & _Concurrency::Executor

        init(_ executor: any SerialExecutor & _Concurrency::Executor) {
            self.executor = executor
        }

        nonisolated var unownedExecutor: UnownedSerialExecutor {
            unsafe executor.asUnownedSerialExecutor()
        }

        func check(_ check: @Sendable () -> Bool?) -> Bool? {
            check()
        }

        func runsOwnTimedJob(_ enqueue: @escaping @Sendable (UnownedJob) -> Void) async -> Duration {
            let target = executor
            let start = ContinuousClock.now
            await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                let hand = Thread.Executor.Test.Hand(then: target) { job in enqueue(job) }
                Task(executorPreference: hand) { @concurrent in done.resume() }
            }
            return ContinuousClock.now - start
        }
    }

    static func runsPendingAtShutdown(
        _ enqueue: @escaping @Sendable (UnownedJob) -> Void,
        shutdown: () -> Void
    ) async -> Bool {
        let other = Thread.Executor()
        defer { other.shutdown() }
        let ran = Kernel.Thread.Test.Box(false)
        let scheduled = Thread.Gate()
        let hand = Thread.Executor.Test.Hand(then: other) { job in
            enqueue(job)
            scheduled.open()
        }
        let task = Task(executorPreference: hand) { ran.withLock { $0 = true } }
        guard await scheduled.opened(within: .seconds(5)) else { return false }
        shutdown()
        await task.value
        return ran.withLock { $0 }
    }

    @Suite(.timeLimit(.minutes(1)))
    struct Test {

        @Test
        func `Cooperative runs a job at its instant, knows its thread, and holds a timed job of its own thread`() async throws {
            let cooperative = Thread.Executor.Cooperative()
            let running = try Kernel.Thread.spawn { cooperative.run() }
            let elapsed = await `Thread.Executor.Requirements Tests`.runsAt(on: cooperative) { job, instant in
                cooperative.enqueue(ExecutorJob(job), at: instant, clock: ContinuousClock())
            }
            #expect(elapsed >= .milliseconds(50))
            let owner = `Thread.Executor.Requirements Tests`.Owner(cooperative)
            let inside = await owner.check {
                cooperative.checkIsolated()
                return cooperative.isIsolatingCurrentContext()
            }
            #expect(inside == true)
            let own = await owner.runsOwnTimedJob { job in
                cooperative.enqueue(ExecutorJob(job), after: .milliseconds(50), clock: ContinuousClock())
            }
            #expect(own >= .milliseconds(50))
            cooperative.stop()
            try running.join()
        }

        #if !os(Windows)
            @Test
            func `Polling and Completion run a job at its instant and at shutdown one that is not due`() async throws {
                let polling = Thread.Executor.Polling(source: try Kernel.Event.Source.platform()) { events in
                    do { try events { _ in } } catch {}
                    return .continue
                }
                let polled = await `Thread.Executor.Requirements Tests`.runsAt(on: polling) { job, instant in
                    polling.enqueue(ExecutorJob(job), at: instant, clock: ContinuousClock())
                }
                #expect(polled >= .milliseconds(50))
                #expect(
                    await `Thread.Executor.Requirements Tests`.runsPendingAtShutdown(
                        { job in
                            polling.enqueue(ExecutorJob(job), after: .seconds(30), clock: ContinuousClock())
                        },
                        shutdown: { polling.shutdown() }
                    )
                )

                let kernel: Kernel.Completion
                do {
                    kernel = try Kernel.Completion.platform()
                } catch {
                    kernel = Thread.Executor.Completion.Test.timedKernel()
                }
                let completion = Thread.Executor.Completion(kernel: kernel) { events in
                    do { try events { _ in } } catch {}
                    return .continue
                }
                let completed = await `Thread.Executor.Requirements Tests`.runsAt(on: completion) { job, instant in
                    completion.enqueue(ExecutorJob(job), at: instant, clock: ContinuousClock())
                }
                #expect(completed >= .milliseconds(50))
                #expect(
                    await `Thread.Executor.Requirements Tests`.runsPendingAtShutdown(
                        { job in
                            completion.enqueue(ExecutorJob(job), after: .seconds(30), clock: ContinuousClock())
                        },
                        shutdown: { completion.shutdown() }
                    )
                )
            }
        #endif

        @Test
        func `Cooperative and Stealing run a timed job that is not due when they shut down`() async {
            let cooperative = Thread.Executor.Cooperative()
            #expect(
                await `Thread.Executor.Requirements Tests`.runsPendingAtShutdown(
                    { job in
                        cooperative.enqueue(ExecutorJob(job), after: .seconds(30), clock: ContinuousClock())
                    },
                    shutdown: { cooperative.shutdown() }
                )
            )
            let pool = Thread.Executor.Stealing(.init(count: 1))
            #expect(
                await `Thread.Executor.Requirements Tests`.runsPendingAtShutdown(
                    { job in
                        pool.enqueue(ExecutorJob(job), after: .seconds(30), clock: ContinuousClock())
                    },
                    shutdown: { pool.shutdown() }
                )
            )
        }

        @Test
        func `Stealing runs a job at its instant, and a timed job of its own worker`() async {
            let pool = Thread.Executor.Stealing(.init(count: 2))
            defer { pool.shutdown() }
            let elapsed = await `Thread.Executor.Requirements Tests`.runsAt(on: pool) { job, instant in
                pool.enqueue(ExecutorJob(job), at: instant, clock: ContinuousClock())
            }
            #expect(elapsed >= .milliseconds(50))
            let own = await Task(executorPreference: pool) { () -> Duration in
                let start = ContinuousClock.now
                await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                    let hand = Thread.Executor.Test.Hand(then: pool) { job in
                        pool.enqueue(ExecutorJob(job), after: .milliseconds(50), clock: ContinuousClock())
                    }
                    Task(executorPreference: hand) { done.resume() }
                }
                return ContinuousClock.now - start
            }.value
            #expect(own >= .milliseconds(50))
        }

        @Test
        func `Sharded check holds on a shard thread`() async {
            let pool = Thread.Executor.Sharded(.init(count: 2))
            defer { pool.shutdown() }
            let inside = await Task(executorPreference: pool.next()) { () -> Bool? in
                pool.check()
                return pool.isIsolatingCurrentContext()
            }.value
            #expect(inside == true)
        }

        @Test
        func `Stealing options take every available processor when no count is given`() {
            #expect(Thread.Executor.Stealing.Options().count == .available)
        }

        #if !(os(macOS) || os(iOS) || os(tvOS) || os(watchOS) || os(visionOS))
            @Test
            func `Main.shared runs until its condition holds, runs a job at its instant and knows its thread`() async {
                await Thread.Executor.Test.Turn.exit.take()
                defer { Thread.Executor.Test.Turn.exit.give() }

                await #expect(processExitsWith: .success) {
                    let main = Thread.Executor.Main.shared
                    main.runUntil { true }
                    let running = try Kernel.Thread.spawn { main.run() }
                    let elapsed = await `Thread.Executor.Requirements Tests`.runsAt(on: main) { job, instant in
                        main.enqueue(ExecutorJob(job), at: instant, clock: ContinuousClock())
                    }
                    precondition(elapsed >= .milliseconds(50), "ran early")
                    let inside = await `Thread.Executor.Requirements Tests`.Owner(main).check {
                        main.checkIsolated()
                        return main.isIsolatingCurrentContext()
                    }
                    precondition(inside == true, "Main.shared does not know its thread")
                    main.stop()
                    try running.join()
                }
            }
        #endif
    }
}
