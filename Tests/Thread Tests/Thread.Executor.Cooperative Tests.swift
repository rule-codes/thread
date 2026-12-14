import Synchronization
import Testing

@testable import Thread

extension Thread.Executor.Cooperative {
    enum Test {
        @Suite struct Unit {}
        @Suite struct Integration {}
    }
}

private actor Cooperator {
    nonisolated let cooperative: Thread.Executor.Cooperative
    var value: Int = 0

    init(_ cooperative: Thread.Executor.Cooperative) {
        self.cooperative = cooperative
    }
}

extension Cooperator {
    nonisolated var unownedExecutor: UnownedSerialExecutor {
        unsafe cooperative.asUnownedSerialExecutor()
    }

    func increment() { value += 1 }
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

private final class OneShot: Sendable {
    private let resumed = Atomic<Bool>(false)

    func claim() -> Bool {
        !resumed.exchange(true, ordering: .sequentiallyConsistent)
    }
}

private func withDeadline<T: Sendable>(
    _ deadline: Swift.Duration = .seconds(5),
    _ operation: @escaping @Sendable () async -> T
) async -> T? {
    let gate = OneShot()
    return await withCheckedContinuation { (continuation: CheckedContinuation<T?, Never>) in
        Task {
            let value = await operation()
            if gate.claim() { continuation.resume(returning: value) }
        }
        Task {
            do { try await Task.sleep(for: deadline) } catch {}
            if gate.claim() { continuation.resume(returning: nil) }
        }
    }
}

extension Thread.Executor.Cooperative.Test.Unit {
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
        executor.run(until: { true })
        executor.shutdown()
    }

    @Test
    func `enqueue after shutdown asserts in debug builds only`() async {
        await Thread.Executor.Test.Turn.exit.take()
        defer { Thread.Executor.Test.Turn.exit.give() }

        if _isDebugAssertConfiguration() {
            await #expect(processExitsWith: .failure) {
                let executor = Thread.Executor.Cooperative()
                executor.shutdown()
                let helper = Cooperator(executor)

                _ = await withDeadline(.seconds(5)) { await helper.increment() }
            }
        } else {
            await #expect(processExitsWith: .success) {
                let executor = Thread.Executor.Cooperative()
                executor.shutdown()
                let helper = Cooperator(executor)

                _ = await withDeadline(.seconds(2)) { await helper.increment() }
            }
        }
    }
}

extension Thread.Executor.Cooperative.Test.Integration {
    @Test(.timeLimit(.minutes(1)))
    func `run while another thread runs the executor traps instead of sharing its queue`() async {
        await Thread.Executor.Test.Turn.exit.take()
        defer { Thread.Executor.Test.Turn.exit.give() }

        await #expect(processExitsWith: .failure) {
            let executor = Thread.Executor.Cooperative()
            let thread = Kernel.Thread.Handle.Reference(
                Kernel.Thread.trap { executor.run() }
            )
            try await Task.sleep(for: .milliseconds(100))
            executor.run()
            _ = thread
        }
    }

    @Test
    func `run returns on shutdown from another thread`() async {
        let executor = Thread.Executor.Cooperative()

        let thread = Kernel.Thread.Handle.Reference(
            Kernel.Thread.trap { executor.run() }
        )

        do { try await Task.sleep(for: .milliseconds(50)) } catch {}
        executor.shutdown()

        do throws(Kernel.Thread.Error) {
            try thread.join()
        } catch {
        }
    }

    @Test
    func `stop causes run to return`() async {
        let executor = Thread.Executor.Cooperative()

        let thread = Kernel.Thread.Handle.Reference(
            Kernel.Thread.trap { executor.run() }
        )

        do { try await Task.sleep(for: .milliseconds(50)) } catch {}
        executor.stop()

        do throws(Kernel.Thread.Error) {
            try thread.join()
        } catch {
        }

        executor.shutdown()
    }

    @Test
    func `stop from another thread causes run(until:) to return`() async {
        let executor = Thread.Executor.Cooperative()

        let thread = Kernel.Thread.Handle.Reference(
            Kernel.Thread.trap { executor.run(until: { false }) }
        )

        do { try await Task.sleep(for: .milliseconds(50)) } catch {}
        executor.stop()

        do throws(Kernel.Thread.Error) {
            try thread.join()
        } catch {
        }
        executor.shutdown()
    }

    @Test
    func `actor method runs on donated thread`() async {
        let executor = Thread.Executor.Cooperative()
        let helper = Cooperator(executor)

        let thread = Kernel.Thread.Handle.Reference(
            Kernel.Thread.trap { executor.run() }
        )

        do { try await Task.sleep(for: .milliseconds(50)) } catch {}

        await helper.increment()
        let result = await helper.value
        #expect(result == 1)

        executor.shutdown()

        do throws(Kernel.Thread.Error) {
            try thread.join()
        } catch {
        }
    }

    @Test(.timeLimit(.minutes(2)))
    func `each job runs once under many producers`() async {
        let executor = Thread.Executor.Cooperative()
        let producers = 8
        let perProducer = 500
        let tally = Tally(executor, slots: producers * perProducer)

        let thread = Kernel.Thread.Handle.Reference(
            Kernel.Thread.trap { executor.run() }
        )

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

    @Test
    func `shutdown dominates stop`() async {
        let executor = Thread.Executor.Cooperative()

        let thread = Kernel.Thread.Handle.Reference(
            Kernel.Thread.trap { executor.run() }
        )

        do { try await Task.sleep(for: .milliseconds(50)) } catch {}

        executor.stop()
        executor.shutdown()

        do throws(Kernel.Thread.Error) {
            try thread.join()
        } catch {
        }
    }
}

extension Thread.Executor.Cooperative.Test.Unit {

    @Test(.timeLimit(.minutes(1)))
    func `high jobs run before an earlier low job, which runs within the fairness bound`() async throws {
        let cooperative = Thread.Executor.Cooperative()
        let order = Thread.Executor.Test.Order()
        let tasks = await order.enqueue(high: 40, on: cooperative) { Int(clamping: cooperative.hops.capture()) }
        let running = try Kernel.Thread.spawn { cooperative.run(until: { order.ran.count == 41 }) }
        try running.join()
        #expect(order.isFair)
        for task in tasks { await task.value }
        cooperative.shutdown()
    }
}
