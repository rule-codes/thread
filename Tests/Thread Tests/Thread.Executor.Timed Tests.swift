import Kernel_Completion
import Kernel_Event
import Kernel_Test_Support
import Kernel_Thread
import Standard_Library_Extensions_Test_Support
import Testing

@testable import Thread

@Suite
struct `Thread.Executor.Timed Tests` {}

extension `Thread.Executor.Timed Tests` {

    private actor Owner {
        nonisolated let executor: Thread.Executor

        init(_ executor: Thread.Executor) {
            self.executor = executor
        }

        nonisolated var unownedExecutor: UnownedSerialExecutor {
            unsafe executor.asUnownedSerialExecutor()
        }

        func run<Source: _Concurrency.Clock<Duration> & Sendable>(on clock: Source) async -> Duration {
            let executor = self.executor
            let start = clock.now
            return await withCheckedContinuation { (done: CheckedContinuation<Duration, Never>) in
                let hand = Thread.Executor.Test.Hand(then: executor) { job in
                    precondition(executor.isIsolatingCurrentContext() == true, "the timed enqueue is on the loop's own thread")
                    executor.enqueue(ExecutorJob(job), after: .milliseconds(100), clock: clock)
                }
                Task(executorPreference: hand) { @concurrent in
                    done.resume(returning: start.duration(to: clock.now))
                }
            }
        }
    }

    @Test(.bug("https://github.com/rule-codes/Issues/issues/428"))
    func `Thread.Executor runs no timed job before its deadline, and two whose tolerances overlap in one wake`() async {
        let executor = Thread.Executor()
        defer { executor.shutdown() }
        let ran = await Thread.Executor.Test.Timed.run(on: executor, measuring: ContinuousClock()) { job, delay, tolerance in
            executor.enqueue(ExecutorJob(job), after: delay, tolerance: tolerance, clock: ContinuousClock())
        }
        #expect(Thread.Executor.Test.Timed.onTime(ran), "ran at \(ran)")
        #expect(executor.timed.jobs == 2)
        #expect(executor.timed.wakes == 1)
    }

    @Test(.bug("https://github.com/rule-codes/Issues/issues/428"))
    func `Thread.Executor holds a timed job enqueued on its own thread, and an instant on the suspending clock`() async {
        let executor = Thread.Executor()
        defer { executor.shutdown() }
        let own = await Owner(executor).run(on: ContinuousClock())
        #expect(own >= .milliseconds(100), "ran at \(own)")
        let suspending = await Thread.Executor.Test.Timed.run(on: executor, measuring: ContinuousClock()) { job, delay, tolerance in
            let clock = SuspendingClock()
            executor.enqueue(ExecutorJob(job), at: clock.now.advanced(by: delay), tolerance: tolerance, clock: clock)
        }
        #expect(Thread.Executor.Test.Timed.onTime(suspending), "ran at \(suspending)")
        #expect(executor.timed.jobs == 3)
        #expect(executor.timed.wakes == 2)
    }

    @Test(.bug("https://github.com/rule-codes/Issues/issues/428"))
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

    @Test(.hang, .bug("https://github.com/rule-codes/Issues/issues/428"), arguments: [Swift.Duration(attoseconds: .max), .seconds(Int64.max)])
    func `a job after a delay no clock can count waits, and runs when its executor shuts down`(delay: Swift.Duration) async {
        let executor = Thread.Executor()
        let pool = Thread.Executor.Stealing(.init(count: 1))
        let other = Thread.Executor()
        defer { other.shutdown() }
        let hands = [
            Thread.Executor.Test.Hand(then: other) { executor.enqueue(ExecutorJob($0), after: delay, clock: ContinuousClock()) },
            Thread.Executor.Test.Hand(then: other) { executor.enqueue(ExecutorJob($0), after: delay, clock: SuspendingClock()) },
            Thread.Executor.Test.Hand(then: other) { pool.enqueue(ExecutorJob($0), after: delay, clock: ContinuousClock()) },
            Thread.Executor.Test.Hand(then: other) { pool.enqueue(ExecutorJob($0), after: delay, clock: SuspendingClock()) },
        ]
        let ran = Kernel.Thread.Test.Box(0)
        let tasks = hands.map { hand in
            Task(executorPreference: hand) { ran.withLock { $0 += 1 } }
        }
        await Task(executorPreference: executor) {}.value
        await Task(executorPreference: pool) {}.value
        #expect(ran.withLock { $0 } == 0)
        executor.shutdown()
        pool.shutdown()
        for task in tasks { await task.value }
        #expect(ran.withLock { $0 } == 4)
    }

    private static func reschedules<Target: TaskExecutor>(
        on target: Target,
        timed: (Target) -> Int,
        schedule: @escaping @Sendable (Target, UnownedJob) -> Void,
        shutdown: (Target) -> Void
    ) async -> Bool {
        let scheduled = Kernel.Thread.Test.Box(0)
        let hand = Thread.Executor.Test.Hand { job in
            let earlier = scheduled.withLock {
                defer { $0 += 1 }
                return $0
            }
            if earlier < 2 {
                schedule(target, job)
            } else {
                target.enqueue(job)
            }
        }
        let task = Task(executorPreference: hand) { 42 }
        shutdown(target)
        let answer = await task.value
        return answer == 42 && scheduled.withLock { $0 } >= 2 && timed(target) == 2
    }

    @Test(.hang, .bug("https://github.com/rule-codes/Issues/issues/428"))
    func `a timed job that an executor runs as it shuts down may schedule another, which runs too`() async {
        #expect(
            await Self.reschedules(
                on: Thread.Executor.Stealing(.init(count: 1)),
                timed: \.timed.jobs,
                schedule: { $0.enqueue(ExecutorJob($1), after: .seconds(3600), clock: ContinuousClock()) },
                shutdown: { $0.shutdown() }
            )
        )
        #expect(
            await Self.reschedules(
                on: Thread.Executor(),
                timed: \.timed.jobs,
                schedule: { $0.enqueue(ExecutorJob($1), after: .seconds(3600), clock: ContinuousClock()) },
                shutdown: { $0.shutdown() }
            )
        )
        #expect(
            await Self.reschedules(
                on: Thread.Executor.Completion(kernel: Thread.Executor.Completion.Test.syntheticKernel()) { _ in .continue },
                timed: \.timed.jobs,
                schedule: { $0.enqueue(ExecutorJob($1), after: .seconds(3600), clock: ContinuousClock()) },
                shutdown: { $0.shutdown() }
            )
        )
        #if !os(Windows)
            #expect(
                await Self.reschedules(
                    on: Thread.Executor.Polling(source: Thread.Executor.Polling.Test.syntheticSource()) { _ in .continue },
                    timed: \.timed.jobs,
                    schedule: { $0.enqueue(ExecutorJob($1), after: .seconds(3600), clock: ContinuousClock()) },
                    shutdown: { $0.shutdown() }
                )
            )
        #endif
    }

    @Test(.hang, .bug("https://github.com/rule-codes/Issues/issues/428"))
    func `a job whose instant lies as far back as a duration reaches runs at once`() async {
        let pool = Thread.Executor.Stealing(.init(count: 1))
        for clock in [SuspendingClock(), ContinuousClock()] as [any _Concurrency.Clock<Swift.Duration>] {
            let hand = Thread.Executor.Test.Hand(then: pool) { job in
                pool.enqueue(ExecutorJob(job), after: Swift.Duration(attoseconds: .min), clock: clock)
            }
            #expect(await Task(executorPreference: hand) { 42 }.value == 42)
        }
        pool.shutdown()
    }

    @Test(.hang, .bug("https://github.com/rule-codes/Issues/issues/428"))
    func `a job at an instant further back than a duration reaches runs at once`() async {
        let executor = Thread.Executor()
        let furthest = Swift.Duration(attoseconds: .min)
        let continuous = Thread.Executor.Test.Hand(then: executor) { job in
            executor.enqueue(ExecutorJob(job), at: ContinuousClock.now.advanced(by: furthest), clock: ContinuousClock())
        }
        #expect(await Task(executorPreference: continuous) { 42 }.value == 42)
        let suspending = Thread.Executor.Test.Hand(then: executor) { job in
            executor.enqueue(ExecutorJob(job), at: SuspendingClock.now.advanced(by: furthest), clock: SuspendingClock())
        }
        #expect(await Task(executorPreference: suspending) { 42 }.value == 42)
        executor.shutdown()
    }

    #if os(macOS) || os(iOS) || os(tvOS) || os(watchOS) || os(visionOS)
        @Test(.bug("https://github.com/rule-codes/Issues/issues/428"), arguments: [Swift.Duration(attoseconds: .max), .seconds(Int64.max)])
        func `the delay left to an instant no clock can count is the longest wait`(delay: Swift.Duration) {
            for clock in [SuspendingClock(), ContinuousClock()] as [any _Concurrency.Clock<Swift.Duration>] {
                #expect(Thread.Executor.Timed.Instant(after: delay, clock: clock).delay == Thread.Timeout.longest)
            }
        }
    #endif

    @Test(.bug("https://github.com/rule-codes/Issues/issues/428"))
    func `an instant is kept on the clock that measures it`() {
        let suspending = Thread.Executor.Timed.Instant(after: .zero, clock: SuspendingClock())
        guard case .suspending = suspending else {
            Issue.record("the suspending clock gave \(suspending)")
            return
        }
        let continuous = Thread.Executor.Timed.Instant(after: .zero, clock: ContinuousClock())
        guard case .continuous = continuous else {
            Issue.record("the continuous clock gave \(continuous)")
            return
        }
    }

    struct Ticks: _Concurrency.Clock {
        struct Span: DurationProtocol, Hashable {
            var ticks = 0
            static var zero: Self { Self() }
            static func + (lhs: Self, rhs: Self) -> Self { Self(ticks: lhs.ticks + rhs.ticks) }
            static func - (lhs: Self, rhs: Self) -> Self { Self(ticks: lhs.ticks - rhs.ticks) }
            static func / (lhs: Self, rhs: Int) -> Self { Self(ticks: lhs.ticks / rhs) }
            static func * (lhs: Self, rhs: Int) -> Self { Self(ticks: lhs.ticks * rhs) }
            static func / (lhs: Self, rhs: Self) -> Double { Double(lhs.ticks) / Double(rhs.ticks) }
            static func < (lhs: Self, rhs: Self) -> Bool { lhs.ticks < rhs.ticks }
        }

        struct Instant: InstantProtocol {
            var span = Span()
            func advanced(by duration: Span) -> Self { Self(span: span + duration) }
            func duration(to other: Self) -> Span { other.span - span }
            static func < (lhs: Self, rhs: Self) -> Bool { lhs.span < rhs.span }
        }

        var now: Instant { Instant() }
        var minimumResolution: Span { Span(ticks: 1) }
        func sleep(until deadline: Instant, tolerance: Span?) async throws {}
    }

    @Test
    func `a clock that does not measure in Swift.Duration stops the process and is named as the cause`() async {
        await Thread.Executor.Test.Turn.exit.take()
        defer { Thread.Executor.Test.Turn.exit.give() }

        let result = await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            _ = Thread.Executor.Timed.Instant(after: Ticks.Span(), clock: Ticks())
        }
        if _isDebugAssertConfiguration() {
            let message = result.map { Swift.String(decoding: $0.standardErrorContent, as: UTF8.self) } ?? ""
            #expect(message.contains("a timed job's clock measures in Swift.Duration"))
        }
    }

    @Test(.bug("https://github.com/rule-codes/Issues/issues/428"))
    func `Stealing runs no timed job before its deadline, and two whose tolerances overlap in one wake of a worker`() async {
        let pool = Thread.Executor.Stealing(.init(count: 4))
        defer { pool.shutdown() }
        let ran = await Thread.Executor.Test.Timed.run(on: pool, measuring: ContinuousClock()) { job, delay, tolerance in
            pool.enqueue(ExecutorJob(job), after: delay, tolerance: tolerance, clock: ContinuousClock())
        }
        #expect(Thread.Executor.Test.Timed.onTime(ran), "ran at \(ran)")
        #expect(pool.timed.jobs == 2)

        let single = Thread.Executor.Stealing(.init(count: 1))
        defer { single.shutdown() }
        let alone = await Thread.Executor.Test.Timed.run(on: single, measuring: ContinuousClock()) { job, delay, tolerance in
            single.enqueue(ExecutorJob(job), after: delay, tolerance: tolerance, clock: ContinuousClock())
        }
        #expect(Thread.Executor.Test.Timed.onTime(alone), "ran at \(alone)")
        #expect(single.timed.jobs == 2)
        #expect(single.timed.wakes == 1)
    }

    @Test(.bug("https://github.com/rule-codes/Issues/issues/428"))
    func `Cooperative runs no timed job before its deadline, and two whose tolerances overlap in one wake`() async throws {
        let cooperative = Thread.Executor.Cooperative()
        let running = try Thread.Executor.Test.spawn { try cooperative.run() }
        let ran = await Thread.Executor.Test.Timed.run(on: cooperative, measuring: ContinuousClock()) { job, delay, tolerance in
            cooperative.enqueue(ExecutorJob(job), after: delay, tolerance: tolerance, clock: ContinuousClock())
        }
        cooperative.stop()
        try running.join()
        #expect(Thread.Executor.Test.Timed.onTime(ran), "ran at \(ran)")
        #expect(cooperative.timed.jobs == 2)
        #expect(cooperative.timed.wakes == 1)
    }

    #if !(os(macOS) || os(iOS) || os(tvOS) || os(watchOS) || os(visionOS))
        @Test(.bug("https://github.com/rule-codes/Issues/issues/428"))
        func `Main.shared runs no timed job before its deadline, and two whose tolerances overlap in one wake`() async {
            await Thread.Executor.Test.Turn.exit.take()
            defer { Thread.Executor.Test.Turn.exit.give() }

            await #expect(processExitsWith: .success) {
                let main = Thread.Executor.Main.shared
                let running = try Thread.Executor.Test.spawn { try main.run() }
                let ran = await Thread.Executor.Test.Timed.run(on: main, measuring: ContinuousClock()) { job, delay, tolerance in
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
        @Test(.bug("https://github.com/rule-codes/Issues/issues/428"))
        func `Polling runs no timed job before its deadline, and two whose tolerances overlap in one wake`() async throws {
            let executor = Thread.Executor.Polling(source: try Kernel.Event.Source.platform()) { events in
                do { try events { _ in } } catch {}
                return .continue
            }
            defer { executor.shutdown() }
            let ran = await Thread.Executor.Test.Timed.run(on: executor, measuring: ContinuousClock()) { job, delay, tolerance in
                executor.enqueue(ExecutorJob(job), after: delay, tolerance: tolerance, clock: ContinuousClock())
            }
            #expect(Thread.Executor.Test.Timed.onTime(ran), "ran at \(ran)")
            #expect(executor.timed.jobs == 2)
            #expect(executor.timed.wakes == 1)

            let suspending = await Thread.Executor.Test.Timed.run(on: executor, measuring: ContinuousClock()) { job, delay, tolerance in
                executor.enqueue(ExecutorJob(job), after: delay, tolerance: tolerance, clock: SuspendingClock())
            }
            #expect(Thread.Executor.Test.Timed.onTime(suspending), "ran at \(suspending)")
            #expect(executor.timed.wakes == 2)
        }
    #endif

    @Test(.bug("https://github.com/rule-codes/Issues/issues/428"))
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
        let ran = await Thread.Executor.Test.Timed.run(on: executor, measuring: ContinuousClock()) { job, delay, tolerance in
            executor.enqueue(ExecutorJob(job), after: delay, tolerance: tolerance, clock: ContinuousClock())
        }
        #expect(Thread.Executor.Test.Timed.onTime(ran), "ran at \(ran)")
        #expect(executor.timed.jobs == 2)
        #expect(executor.timed.wakes == 1)
    }
}
