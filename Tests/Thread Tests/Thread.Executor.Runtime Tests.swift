import Kernel_Test_Support
import Kernel_Thread
import Standard_Library_Extensions_Test_Support
import Testing

@testable import Thread

extension Executor.Runtime {
    enum Test {}
}

@Suite
struct `Thread.Executor.Runtime Tests` {}

extension `Thread.Executor.Runtime Tests` {
    @Test
    func `single-thread executor reports running before shutdown`() {
        let executor = Thread.Executor()
        #expect(executor.runtime == .running)
        executor.shutdown()
    }

    @Test
    func `single-thread executor reports terminated after shutdown returns`() {
        let executor = Thread.Executor()
        executor.shutdown()
        #expect(executor.runtime == .terminated)
    }

    @Test
    func `sharded pool reports running before shutdown`() {
        let pool = Thread.Executor.Sharded(.init(count: 2))
        #expect(pool.runtime == .running)
        pool.shutdown()
    }

    @Test
    func `sharded pool reports terminated after shutdown returns`() {
        let pool = Thread.Executor.Sharded(.init(count: 2))
        pool.shutdown()
        #expect(pool.runtime == .terminated)
    }

    @Test
    func `stealing pool reports running before shutdown`() {
        let pool = Thread.Executor.Stealing(.init(count: 2))
        #expect(pool.runtime == .running)
        pool.shutdown()
    }

    @Test
    func `stealing pool reports terminated after shutdown returns`() {
        let pool = Thread.Executor.Stealing(.init(count: 2))
        pool.shutdown()
        #expect(pool.runtime == .terminated)
    }
}

extension `Thread.Executor.Runtime Tests` {
    @Test
    func `sharded pool of one shard aggregates the single shard's state`() {
        let pool = Thread.Executor.Sharded(.init(count: 1))
        #expect(pool.runtime == .running)
        pool.shutdown()
        #expect(pool.runtime == .terminated)
    }

    @Test
    func `stealing pool of one worker aggregates the single worker's state`() {
        let pool = Thread.Executor.Stealing(.init(count: 1))
        #expect(pool.runtime == .running)
        pool.shutdown()
        #expect(pool.runtime == .terminated)
    }

    @Test
    func `runtime is a pure read -- repeated reads do not change observed state`() {
        let executor = Thread.Executor()
        #expect(executor.runtime == .running)
        #expect(executor.runtime == .running)
        executor.shutdown()
        #expect(executor.runtime == .terminated)
        #expect(executor.runtime == .terminated)
    }
}

extension Executor.Runtime.Test {

    struct Drained {
        var accepted: [Bool?]
        var late: Bool?
        var draining: Executor.Runtime
        var ended: Executor.Runtime
    }

    fileprivate struct Gate {
        var started = false
        var released = false
    }

    static func drain<Source: _Concurrency.Clock<Swift.Duration>>(
        _ executor: some TaskExecutor,
        polling clock: Source,
        isolated: @escaping @Sendable () -> Bool?,
        runtime: @escaping @Sendable () -> Executor.Runtime,
        shutdown: @escaping @Sendable () -> Void
    ) async throws -> Drained {
        let gate = Kernel.Thread.Test.Harness(Gate())
        let blocker = Task(executorPreference: executor) {
            gate.update { $0.started = true }
            do { try gate.wait(until: { $0.released }, timeout: .seconds(10)) } catch {}
        }
        try gate.wait(until: { $0.started }, timeout: .seconds(10))

        let accepted = (0..<8).map { _ in Task(executorPreference: executor) { isolated() } }
        let ending = try Kernel.Thread.spawn { shutdown() }
        await Thread.Executor.Test.Order.until(polling: clock) { runtime() != .running }
        let draining = runtime()
        let late = Task(executorPreference: executor) { isolated() }

        gate.update { $0.released = true }
        try ending.join()
        await blocker.value
        var results: [Bool?] = []
        for task in accepted { results.append(await task.value) }
        return Drained(accepted: results, late: await late.value, draining: draining, ended: runtime())
    }
}

extension `Thread.Executor.Runtime Tests` {

    @Test(.hang, .bug("https://github.com/rule-codes/Issues/issues/428"))
    func `Thread.Executor runs every accepted job and a job enqueued while draining on its thread, then terminates`() async throws {
        let executor = Thread.Executor()
        let drained = try await Executor.Runtime.Test.drain(
            executor,
            polling: ContinuousClock(),
            isolated: { executor.isIsolatingCurrentContext() },
            runtime: { executor.runtime },
            shutdown: { executor.shutdown() }
        )
        #expect(drained.accepted == [Bool?](repeating: true, count: 8))
        #expect(drained.late == true)
        #expect(drained.draining == .draining)
        #expect(drained.ended == .terminated)
    }

    @Test(.hang, .bug("https://github.com/rule-codes/Issues/issues/428"))
    func `Stealing runs every accepted job and a job enqueued while draining on a worker, then terminates`() async throws {
        let pool = Thread.Executor.Stealing(.init(count: 1))
        let drained = try await Executor.Runtime.Test.drain(
            pool,
            polling: ContinuousClock(),
            isolated: { pool.isIsolatingCurrentContext() },
            runtime: { pool.runtime },
            shutdown: { pool.shutdown() }
        )
        #expect(drained.accepted == [Bool?](repeating: true, count: 8))
        #expect(drained.late == true)
        #expect(drained.draining == .draining)
        #expect(drained.ended == .terminated)
    }

    #if !os(Windows)
        @Test(.hang, .bug("https://github.com/rule-codes/Issues/issues/428"))
        func `Polling runs every accepted job and a job enqueued while draining on its thread, then terminates`() async throws {
            let executor = Thread.Executor.Polling(
                source: Thread.Executor.Polling.Test.syntheticSource()
            ) { _ in .continue }
            #expect(executor.runtime == .running)
            let drained = try await Executor.Runtime.Test.drain(
                executor,
                polling: ContinuousClock(),
                isolated: { executor.isIsolatingCurrentContext() },
                runtime: { executor.runtime },
                shutdown: { executor.shutdown() }
            )
            #expect(drained.accepted == [Bool?](repeating: true, count: 8))
            #expect(drained.late == true)
            #expect(drained.draining == .draining)
            #expect(drained.ended == .terminated)
        }
    #endif

    @Test(.hang, .bug("https://github.com/rule-codes/Issues/issues/428"))
    func `Completion runs every accepted job and a job enqueued while draining on its thread, then terminates`() async throws {
        let executor = Thread.Executor.Completion(
            kernel: Thread.Executor.Completion.Test.syntheticKernel()
        ) { _ in .continue }
        #expect(executor.runtime == .running)
        let drained = try await Executor.Runtime.Test.drain(
            executor,
            polling: ContinuousClock(),
            isolated: { executor.isIsolatingCurrentContext() },
            runtime: { executor.runtime },
            shutdown: { executor.shutdown() }
        )
        #expect(drained.accepted == [Bool?](repeating: true, count: 8))
        #expect(drained.late == true)
        #expect(drained.draining == .draining)
        #expect(drained.ended == .terminated)
    }

    @Test
    func `Thread.Executor traps on an enqueue after shutdown and names itself`() async {
        await Thread.Executor.Test.Turn.exit.take()
        defer { Thread.Executor.Test.Turn.exit.give() }

        let result = await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            let executor = Thread.Executor()
            executor.shutdown()
            _ = await Task(executorPreference: executor) { 42 }.value
        }
        if _isDebugAssertConfiguration() {
            let message = result.map { Swift.String(decoding: $0.standardErrorContent, as: UTF8.self) } ?? ""
            #expect(message.contains("Thread.Executor.enqueue(_:) after shutdown() closed its inbox"))
        }
    }

    @Test
    func `Stealing traps on an enqueue after shutdown from outside its workers and names itself`() async {
        await Thread.Executor.Test.Turn.exit.take()
        defer { Thread.Executor.Test.Turn.exit.give() }

        let result = await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            let pool = Thread.Executor.Stealing(.init(count: 2))
            pool.shutdown()
            _ = await Task(executorPreference: pool) { 42 }.value
        }
        if _isDebugAssertConfiguration() {
            let message = result.map { Swift.String(decoding: $0.standardErrorContent, as: UTF8.self) } ?? ""
            #expect(message.contains("Thread.Executor.Stealing.enqueue(_:) after shutdown() closed its inbox"))
        }
    }
}

extension `Thread.Executor.Runtime Tests` {
    @Test(.bug("https://github.com/rule-codes/Issues/issues/428"))
    func `Thread.Executor traps on a timed enqueue after shutdown and names itself`() async {
        await Thread.Executor.Test.Turn.exit.take()
        defer { Thread.Executor.Test.Turn.exit.give() }

        let result = await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            let executor = Thread.Executor()
            executor.shutdown()
            let hand = Thread.Executor.Test.Hand { job in
                executor.enqueue(ExecutorJob(job), after: .zero, clock: ContinuousClock())
            }
            await Task(executorPreference: hand) {}.value
        }
        if _isDebugAssertConfiguration() {
            let message = result.map { Swift.String(decoding: $0.standardErrorContent, as: UTF8.self) } ?? ""
            #expect(message.contains("Thread.Executor.enqueue(_:at:tolerance:clock:) after shutdown() closed its inbox"))
        }
    }

    @Test(.bug("https://github.com/rule-codes/Issues/issues/428"))
    func `Cooperative traps on a timed enqueue after shutdown and names itself`() async {
        await Thread.Executor.Test.Turn.exit.take()
        defer { Thread.Executor.Test.Turn.exit.give() }

        let result = await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            let executor = Thread.Executor.Cooperative()
            executor.shutdown()
            let hand = Thread.Executor.Test.Hand { job in
                executor.enqueue(ExecutorJob(job), after: .zero, clock: ContinuousClock())
            }
            await Task(executorPreference: hand) {}.value
        }
        if _isDebugAssertConfiguration() {
            let message = result.map { Swift.String(decoding: $0.standardErrorContent, as: UTF8.self) } ?? ""
            #expect(message.contains("Thread.Executor.Cooperative.enqueue(_:at:tolerance:clock:) after shutdown() closed its inbox"))
        }
    }

    @Test(.bug("https://github.com/rule-codes/Issues/issues/428"))
    func `Completion traps on a timed enqueue after shutdown and names itself`() async {
        await Thread.Executor.Test.Turn.exit.take()
        defer { Thread.Executor.Test.Turn.exit.give() }

        let result = await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            let executor = Thread.Executor.Completion(kernel: Thread.Executor.Completion.Test.syntheticKernel()) { _ in .continue }
            executor.shutdown()
            let hand = Thread.Executor.Test.Hand { job in
                executor.enqueue(ExecutorJob(job), after: .zero, clock: ContinuousClock())
            }
            await Task(executorPreference: hand) {}.value
        }
        if _isDebugAssertConfiguration() {
            let message = result.map { Swift.String(decoding: $0.standardErrorContent, as: UTF8.self) } ?? ""
            #expect(message.contains("Thread.Executor.Completion.enqueue(_:at:tolerance:clock:) after shutdown() closed its inbox"))
        }
    }

    #if !os(Windows)
        @Test(.bug("https://github.com/rule-codes/Issues/issues/428"))
        func `Polling traps on a timed enqueue after shutdown and names itself`() async {
            await Thread.Executor.Test.Turn.exit.take()
            defer { Thread.Executor.Test.Turn.exit.give() }

            let result = await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
                let executor = Thread.Executor.Polling(source: Thread.Executor.Polling.Test.syntheticSource()) { _ in .continue }
                executor.shutdown()
                let hand = Thread.Executor.Test.Hand { job in
                    executor.enqueue(ExecutorJob(job), after: .zero, clock: ContinuousClock())
                }
                await Task(executorPreference: hand) {}.value
            }
            if _isDebugAssertConfiguration() {
                let message = result.map { Swift.String(decoding: $0.standardErrorContent, as: UTF8.self) } ?? ""
                #expect(message.contains("Thread.Executor.Polling.enqueue(_:at:tolerance:clock:) after shutdown() closed its inbox"))
            }
        }
    #endif
}
