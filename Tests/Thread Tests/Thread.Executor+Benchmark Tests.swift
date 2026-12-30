import Benchmark
import Testing

@testable import Thread

extension Thread.Executor.Test.Performance {

    @Test(.timeLimit(.minutes(2)))
    func `benchmark: enqueue and yield on one executor thread`() async throws {
        let executor = Thread.Executor()
        let operations = 10_000
        let receipt = try await Thread.Executor.Test.measure("enqueue and yield", operations: operations) {
            Thread.Executor.Test.block {
                await Task(executorPreference: executor) {
                    for _ in 0..<operations { await Task.yield() }
                }.value
            }
        }
        executor.shutdown()
        #expect(receipt.measurement.values.count == 10)
    }

    @Test(.timeLimit(.minutes(2)))
    func `benchmark: an actor call on its own executor thread`() async throws {
        let executor = Thread.Executor()
        let sink = Thread.Executor.Test.Sink(executor)
        let operations = 10_000
        let receipt = try await Thread.Executor.Test.measure("actor call on its own thread", operations: operations) {
            Thread.Executor.Test.block {
                await Task(executorPreference: executor) {
                    for _ in 0..<operations { await sink.touch() }
                }.value
            }
        }
        executor.shutdown()
        #expect(receipt.measurement.values.count == 10)
    }

    @Test(.timeLimit(.minutes(2)))
    func `benchmark: an actor hop to another executor thread and back`() async throws {
        let home = Thread.Executor()
        let away = Thread.Executor()
        let sink = Thread.Executor.Test.Sink(away)
        let operations = 10_000
        let receipt = try await Thread.Executor.Test.measure("actor hop and back", operations: operations) {
            Thread.Executor.Test.block {
                await Task(executorPreference: home) {
                    for _ in 0..<operations { await sink.touch() }
                }.value
            }
        }
        home.shutdown()
        away.shutdown()
        #expect(receipt.measurement.values.count == 10)
    }
}

extension Thread.Executor.Test.Performance {

    @Test(.timeLimit(.minutes(2)))
    func `benchmark: 8 producers call an actor on one executor thread`() async throws {
        let executor = Thread.Executor()
        let sinks = [Thread.Executor.Test.Sink(executor)]
        let receipt = try await Thread.Executor.Test.measure("serial executor, 8 producers", operations: 8_000) {
            Thread.Executor.Test.block {
                await Thread.Executor.Test.produce(producers: 8, calls: 1_000, into: sinks)
            }
        }
        executor.shutdown()
        #expect(receipt.measurement.values.count == 10)
    }

    @Test(.timeLimit(.minutes(2)))
    func `benchmark: 8 producers call actors on 4 shards`() async throws {
        let sharded = Thread.Executor.Sharded(.init(count: 4))
        let sinks = (0..<4).map { _ in
            Thread.Executor.Test.Sink(sharded.next())
        }
        let receipt = try await Thread.Executor.Test.measure("sharded executor, 8 producers", operations: 8_000) {
            Thread.Executor.Test.block {
                await Thread.Executor.Test.produce(producers: 8, calls: 1_000, into: sinks)
            }
        }
        sharded.shutdown()
        #expect(receipt.measurement.values.count == 10)
    }

    @Test(.timeLimit(.minutes(2)))
    func `benchmark: 8 producers yield on a stealing pool of 4 workers`() async throws {
        let pool = Thread.Executor.Stealing(.init(count: 4))
        let receipt = try await Thread.Executor.Test.measure("stealing executor, 8 producers", operations: 8_000) {
            Thread.Executor.Test.block {
                await withTaskGroup(of: Void.self) { group in
                    for _ in 0..<8 {
                        group.addTask(executorPreference: pool) {
                            for _ in 0..<1_000 { await Task.yield() }
                        }
                    }
                }
            }
        }
        pool.shutdown()
        #expect(receipt.measurement.values.count == 10)
    }

    @Test(.timeLimit(.minutes(2)))
    func `benchmark: 8 producers call an actor on a cooperative executor`() async throws {
        let cooperative = Thread.Executor.Cooperative()
        let sinks = [Thread.Executor.Test.Sink(cooperative)]
        let receipt = try await Thread.Executor.Test.measure("cooperative executor, 8 producers", operations: 8_000) {
            let done = Thread.Gate()
            Task.detached {
                await Thread.Executor.Test.produce(producers: 8, calls: 1_000, into: sinks)
                done.open()
                cooperative.stop()
            }
            Thread.Executor.Test.drive { try cooperative.run(until: { done.isOpen }) }
        }
        cooperative.shutdown()
        #expect(receipt.measurement.values.count == 10)
    }
}
