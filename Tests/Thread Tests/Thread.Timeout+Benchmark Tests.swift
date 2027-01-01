import Benchmark
import Standard_Library_Extensions_Test_Support
import Synchronization
import Testing

@testable import Thread

extension Thread.Executor.Test.Performance {

    @Test(.hang)
    func `benchmark: a timeout timer armed and cancelled`() async throws {
        let operations = 1_000
        let receipt = try await Thread.Executor.Test.measure("timer armed and cancelled", operations: operations) {
            for _ in 0..<operations {
                let timer = Thread.Timeout.Timer(after: .seconds(60)) {}
                timer.cancel()
            }
        }
        #expect(receipt.measurement.values.count == 10)
    }

    @Test(.hang)
    func `benchmark: an answer that comes before its timeout`() async throws {
        let operations = 1_000
        let receipt = try await Thread.Executor.Test.measure("answer before the timeout", operations: operations) {
            Thread.Executor.Test.block {
                for _ in 0..<operations {
                    _ = await Thread.Timeout.answer(within: .seconds(60)) { 1 }
                }
            }
        }
        #expect(receipt.measurement.values.count == 10)
    }

    @Test(.hang)
    func `benchmark: a pause of one millisecond`() async throws {
        let operations = 20
        let receipt = try await Thread.Executor.Test.measure("pause of 1 ms", operations: operations) {
            Thread.Executor.Test.block {
                for _ in 0..<operations { await Thread.Timeout.pause(.milliseconds(1)) }
            }
        }
        #expect(receipt.measurement.values.count == 10)
    }

    @Test(.hang, .bug("https://github.com/rule-codes/Issues/issues/428"))
    func `benchmark: 1000 timed jobs enqueued on one executor thread`() async throws {
        let executor = Thread.Executor()
        let operations = 1_000
        let receipt = try await Thread.Executor.Test.measure("timed jobs on one executor thread", operations: operations) {
            let gate = Thread.Gate()
            let remaining = Atomic<Int>(operations)
            for _ in 0..<operations {
                let hand = Thread.Executor.Test.Hand(then: executor) { job in
                    executor.enqueue(ExecutorJob(job), after: .milliseconds(1), clock: ContinuousClock())
                }
                Task(executorPreference: hand) {
                    if remaining.subtract(1, ordering: .acquiringAndReleasing).newValue == 0 { gate.open() }
                }
            }
            gate.wait()
        }
        executor.shutdown()
        #expect(receipt.measurement.values.count == 10)
    }
}
