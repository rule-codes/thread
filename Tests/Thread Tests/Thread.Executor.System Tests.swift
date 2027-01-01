#if os(Windows)
    import Kernel_Test_Support
    import Kernel_Thread
    import Synchronization
    import Testing

    import Thread

    @Suite
    struct `Thread.Executor.System Tests` {}

    private final class Count: Sendable {
        private let running = Atomic<Int>(0)
        private let highest = Atomic<Int>(0)
        private let done = Atomic<Int>(0)

        var peak: Int { highest.load(ordering: .sequentiallyConsistent) }
        var completed: Int { done.load(ordering: .sequentiallyConsistent) }

        func enter() -> Int {
            let now = running.add(1, ordering: .sequentiallyConsistent).newValue
            var seen = highest.load(ordering: .sequentiallyConsistent)
            while now > seen {
                let (exchanged, original) = highest.compareExchange(expected: seen, desired: now, ordering: .sequentiallyConsistent)
                if exchanged { break }
                seen = original
            }
            return now
        }

        func leave() {
            running.subtract(1, ordering: .sequentiallyConsistent)
            done.add(1, ordering: .sequentiallyConsistent)
        }
    }

    extension `Thread.Executor.System Tests` {

        @Test
        func `a task that prefers the executor runs on a pool thread`() async {
            let system = Thread.Executor.System()
            defer { system.shutdown() }
            let inside = await Task(executorPreference: system) { system.isIsolatingCurrentContext() }.value
            #expect(inside == true)
            #expect(system.isIsolatingCurrentContext() == false)
        }

        @Test
        func `many jobs all run`() async {
            let system = Thread.Executor.System()
            defer { system.shutdown() }
            let count = Count()
            await withTaskGroup(of: Void.self) { group in
                for _ in 0..<2000 {
                    group.addTask(executorPreference: system) {
                        _ = count.enter()
                        count.leave()
                    }
                }
            }
            #expect(count.completed == 2000)
        }

        @Test
        func `no more jobs run at once than the pool's greatest count`() async throws {
            let system = Thread.Executor.System(pool: try .init(limits: .init(least: 2, greatest: 2)))
            defer { system.shutdown() }
            let count = Count()
            let full = Thread.Gate()
            await withTaskGroup(of: Void.self) { group in
                for _ in 0..<32 {
                    group.addTask(executorPreference: system) {
                        if count.enter() == 2 { full.open() }
                        full.wait()
                        count.leave()
                    }
                }
            }
            #expect(count.completed == 32)
            #expect(count.peak == 2)
        }

        @Test
        func `shutting down with work waiting loses no job`() async throws {
            let system = Thread.Executor.System(pool: try .init(limits: .init(least: 1, greatest: 1)))
            let count = Count()
            let gate = Thread.Gate()
            let blocker = Task(executorPreference: system) { gate.wait() }
            let tasks = (0..<100).map { _ in
                Task(executorPreference: system) {
                    _ = count.enter()
                    count.leave()
                }
            }
            gate.open()
            system.shutdown()
            #expect(system.runtime == .terminated)
            #expect(count.completed == 100)
            await blocker.value
            for task in tasks { await task.value }
        }

        @Test(.bug("https://github.com/rule-codes/Issues/issues/428"))
        func `a job with a deadline runs no earlier than it, and two whose tolerances overlap in one wake`() async {
            let system = Thread.Executor.System()
            defer { system.shutdown() }
            let ran = await Thread.Executor.Test.Timed.run(on: system, measuring: ContinuousClock()) { job, delay, tolerance in
                system.enqueue(ExecutorJob(job), after: delay, tolerance: tolerance, clock: ContinuousClock())
            }
            #expect(Thread.Executor.Test.Timed.onTime(ran), "ran at \(ran)")
            #expect(system.timed.jobs == 2)
            #expect(system.timed.wakes == 1)
        }

        @Test(.bug("https://github.com/rule-codes/Issues/issues/428"))
        func `a timed job that is not due when the executor shuts down runs at once`() async {
            let system = Thread.Executor.System()
            let other = Thread.Executor()
            defer { other.shutdown() }
            let ran = Kernel.Thread.Test.Box(false)
            let scheduled = Thread.Gate()
            let hand = Thread.Executor.Test.Hand(then: other) { job in
                system.enqueue(ExecutorJob(job), after: .seconds(30), clock: ContinuousClock())
                scheduled.open()
            }
            let task = Task(executorPreference: hand) { ran.withLock { $0 = true } }
            scheduled.wait()
            system.shutdown()
            await task.value
            #expect(ran.withLock { $0 })
        }
    }
#endif
