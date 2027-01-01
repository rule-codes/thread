import Kernel_Test_Support
import Kernel_Thread
import Standard_Library_Extensions_Test_Support
import Synchronization
import Testing

@testable import Thread

extension Thread.Executor.Cooperative {
    enum Test {}
}

@Suite
struct `Thread.Executor.Cooperative Tests` {}

private actor Cooperator {
    nonisolated let cooperative: Thread.Executor.Cooperative
    nonisolated let queued: Thread.Executor.Test.Queued<Thread.Executor.Cooperative>
    var value: Int = 0

    init(_ cooperative: Thread.Executor.Cooperative) {
        self.cooperative = cooperative
        self.queued = .init(cooperative)
    }
}

extension Cooperator {
    nonisolated var unownedExecutor: UnownedSerialExecutor {
        unsafe queued.asUnownedSerialExecutor()
    }

    func increment() { value += 1 }

    func check() -> Bool? { cooperative.isIsolatingCurrentContext() }

    func block(started: Kernel.Thread.Test.Harness<Bool>, released: Kernel.Thread.Test.Harness<Bool>) {
        started.update { $0 = true }
        do { try released.wait(until: { $0 }, timeout: .seconds(10)) } catch {}
    }
}

private actor Tally {
    nonisolated let cooperative: Thread.Executor.Cooperative
    var runs: [Int]

    init(_ cooperative: Thread.Executor.Cooperative, slots: Int) {
        self.cooperative = cooperative
        self.runs = [Int](repeating: 0, count: slots)
    }

    nonisolated var unownedExecutor: UnownedSerialExecutor {
        unsafe cooperative.asUnownedSerialExecutor()
    }

    func mark(_ slot: Int) { runs[slot] += 1 }
}

extension `Thread.Executor.Cooperative Tests` {
    @Test
    func `create and shutdown`() {
        let executor = Thread.Executor.Cooperative()
        executor.shutdown()
    }

    @Test
    func `stop without prior run is a no-op`() {
        let executor = Thread.Executor.Cooperative()
        executor.stop()
        executor.shutdown()
    }

    @Test
    func `run(until:) returns immediately when condition is already true`() {
        let executor = Thread.Executor.Cooperative()
        Thread.Executor.Test.drive { try executor.run(until: { true }) }
        executor.shutdown()
    }

    @Test
    func `enqueue after shutdown traps and names the executor`() async {
        await Thread.Executor.Test.Turn.exit.take()
        defer { Thread.Executor.Test.Turn.exit.give() }

        let result = await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            let executor = Thread.Executor.Cooperative()
            executor.shutdown()
            let helper = Cooperator(executor)

            Thread.Executor.Test.Turn.limit(.seconds(60))
            await helper.increment()
        }
        if _isDebugAssertConfiguration() {
            let message = result.map { Swift.String(decoding: $0.standardErrorContent, as: UTF8.self) } ?? ""
            #expect(message.contains("Thread.Executor.Cooperative.enqueue(_:) after shutdown() closed its inbox"))
        }
    }
}

extension `Thread.Executor.Cooperative Tests` {
    @Test(.hang)
    func `run while another thread runs the executor is refused, and the first goes on`() async throws {
        let executor = Thread.Executor.Cooperative()
        let tally = Tally(executor, slots: 2)
        let thread = try Thread.Executor.Test.spawn { try executor.run() }
        await tally.mark(0)
        #expect(throws: Thread.Executor.Error.running) { try executor.run() }
        await tally.mark(1)
        executor.stop()
        try thread.join()
        try executor.run(until: { true })
        executor.shutdown()
    }

    @Test(.hang)
    func `run returns on shutdown from another thread`() async throws {
        let executor = Thread.Executor.Cooperative()

        let thread = try Thread.Executor.Test.spawn { try executor.run() }

        _ = await Cooperator(executor).check()
        executor.shutdown()

        do throws(Kernel.Thread.Error) {
            try thread.join()
        } catch {
        }
    }

    @Test(.hang)
    func `stop causes run to return`() async throws {
        let executor = Thread.Executor.Cooperative()

        let thread = try Thread.Executor.Test.spawn { try executor.run() }

        _ = await Cooperator(executor).check()
        executor.stop()

        do throws(Kernel.Thread.Error) {
            try thread.join()
        } catch {
        }

        executor.shutdown()
    }

    @Test(.hang)
    func `stop from another thread causes run(until:) to return`() async throws {
        let executor = Thread.Executor.Cooperative()

        let thread = try Thread.Executor.Test.spawn { try executor.run(until: { false }) }

        _ = await Cooperator(executor).check()
        executor.stop()

        do throws(Kernel.Thread.Error) {
            try thread.join()
        } catch {
        }
        executor.shutdown()
    }

    @Test(.hang)
    func `actor method runs on donated thread`() async throws {
        let executor = Thread.Executor.Cooperative()
        let helper = Cooperator(executor)

        let thread = try Thread.Executor.Test.spawn { try executor.run() }

        await helper.increment()
        let result = await helper.value
        #expect(result == 1)

        executor.shutdown()

        do throws(Kernel.Thread.Error) {
            try thread.join()
        } catch {
        }
    }

    @Test(.hang)
    func `each job runs once under many producers`() async throws {
        let executor = Thread.Executor.Cooperative()
        let producers = 8
        let perProducer = 500
        let tally = Tally(executor, slots: producers * perProducer)

        let thread = try Thread.Executor.Test.spawn { try executor.run() }

        await withTaskGroup(of: Void.self) { group in
            for producer in 0..<producers {
                group.addTask {
                    var tasks: [Task<Void, Never>] = []
                    for index in 0..<perProducer {
                        let slot = producer * perProducer + index
                        tasks.append(Task { await tally.mark(slot) })
                    }
                    for task in tasks { await task.value }
                }
            }
        }
        let counts = await tally.runs
        #expect(counts.allSatisfy { $0 == 1 })

        executor.shutdown()

        do throws(Kernel.Thread.Error) {
            try thread.join()
        } catch {
        }
    }

    @Test(.hang)
    func `shutdown dominates stop`() async throws {
        let executor = Thread.Executor.Cooperative()

        let thread = try Thread.Executor.Test.spawn { try executor.run() }

        _ = await Cooperator(executor).check()

        executor.stop()
        executor.shutdown()

        do throws(Kernel.Thread.Error) {
            try thread.join()
        } catch {
        }
    }
}

extension `Thread.Executor.Cooperative Tests` {

    @Test(.hang)
    func `high jobs run before an earlier low job, which runs within the fairness bound`() async throws {
        let cooperative = Thread.Executor.Cooperative()
        let order = Thread.Executor.Test.Order()
        let tasks = await order.enqueue(high: 40, on: cooperative)
        let running = try Thread.Executor.Test.spawn { try cooperative.run(until: { order.ran.count == 41 }) }
        try running.join()
        #expect(order.isFair)
        for task in tasks { await task.value }
        cooperative.shutdown()
    }
}

extension `Thread.Executor.Cooperative Tests` {

    @Test
    func `shutdown while another thread runs it drains every accepted job and a job enqueued while draining there`() async {
        await Thread.Executor.Test.Turn.exit.take()
        defer { Thread.Executor.Test.Turn.exit.give() }

        await #expect(processExitsWith: .success) {
            Thread.Executor.Test.Turn.limit(.seconds(60))
            let executor = Thread.Executor.Cooperative()
            let helper = Cooperator(executor)
            let started = Kernel.Thread.Test.Harness(false)
            let released = Kernel.Thread.Test.Harness(false)
            let runner = try Thread.Executor.Test.spawn { try executor.run() }

            let blocker = Task { await helper.block(started: started, released: released) }
            try started.wait(until: { $0 }, timeout: .seconds(10))
            await helper.queued.changes.until { helper.queued.count >= 1 }
            let accepted = (0..<8).map { _ in Task { await helper.check() } }
            await helper.queued.changes.until { helper.queued.count >= 9 }

            executor.shutdown()
            let draining = executor.runtime
            let late = Task { await helper.check() }
            await helper.queued.changes.until { helper.queued.count >= 10 }
            released.update { $0 = true }
            try runner.join()
            await blocker.value

            var results: [Bool?] = []
            for task in accepted { results.append(await task.value) }
            #expect(results == [Bool?](repeating: true, count: 8))
            #expect(await late.value == true)
            #expect(draining == .draining)
            #expect(executor.runtime == .terminated)
        }
    }

    @Test
    func `shutdown with no thread running it drains the accepted jobs on the calling thread`() async {
        await Thread.Executor.Test.Turn.exit.take()
        defer { Thread.Executor.Test.Turn.exit.give() }

        await #expect(processExitsWith: .success) {
            Thread.Executor.Test.Turn.limit(.seconds(60))
            let executor = Thread.Executor.Cooperative()
            let helper = Cooperator(executor)
            #expect(executor.runtime == .running)
            let accepted = (0..<4).map { _ in Task { await helper.check() } }
            await helper.queued.changes.until { helper.queued.count >= 4 }

            executor.shutdown()
            #expect(executor.runtime == .terminated)
            var results: [Bool?] = []
            for task in accepted { results.append(await task.value) }
            #expect(results == [Bool?](repeating: true, count: 4))
            #expect(executor.isIsolatingCurrentContext() == false)
        }
    }

    @Test
    func `checkIsolated off the thread that runs it traps`() async {
        await Thread.Executor.Test.Turn.exit.take()
        defer { Thread.Executor.Test.Turn.exit.give() }

        await #expect(processExitsWith: .failure) {
            Thread.Executor.Cooperative().checkIsolated()
        }
    }
}
