import Benchmark
import Testing

@testable import Thread

extension Thread.Executor.Test.Performance {

    @Test(.timeLimit(.minutes(2)))
    func `benchmark: a pool runs one operation after another`() async throws {
        let pool = Thread.Pool(.init(workers: 1))
        let operations = 2_000
        let receipt = try await Thread.Executor.Test.measure("pool run", operations: operations) {
            Thread.Executor.Test.block {
                for number in 0..<operations {
                    do { _ = try await pool.run { number } } catch {}
                }
            }
        }
        pool.shutdown()
        #expect(receipt.measurement.values.count == 10)
    }
}
