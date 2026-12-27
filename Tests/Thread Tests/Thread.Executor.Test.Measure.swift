import Benchmark
import Benchmark_Clock

@testable import Thread

extension Thread.Executor.Test {

    actor Sink {
        nonisolated let executor: any SerialExecutor

        private var touches = 0

        init(_ executor: any SerialExecutor) {
            self.executor = executor
        }

        nonisolated var unownedExecutor: UnownedSerialExecutor {
            unsafe executor.asUnownedSerialExecutor()
        }

        func touch() { touches &+= 1 }
    }
}

extension Thread.Executor.Test {

    static func measure(
        _ name: Swift.String,
        operations: Int,
        _ operation: @escaping @Sendable () -> Void
    ) async throws -> Benchmark.Receipt<Benchmark.Clock.Observation> {
        let plan = try Benchmark.Plan(warmup: 1, measurements: 10)
        let workload = Benchmark.Workload<Void, Never>(
            setup: {},
            operation: { _ in operation() },
            teardown: { _ in }
        )
        let driver = Thread.Executor()
        let receipt = try await Task(executorPreference: driver) {
            try Benchmark.run(plan: plan, workload: workload, probe: Benchmark.Clock.continuous())
        }.value
        driver.shutdown()
        let durations = receipt.measurement.values.map(\.adjusted).sorted()
        let median = durations[durations.count / 2]
        let nanoseconds =
            Double(median.components.seconds) * 1e9 + Double(median.components.attoseconds) / 1e9
        print(
            "benchmark \(name): \(nanoseconds / Double(operations)) ns per operation, median of \(durations.count) runs of \(operations)"
        )
        return receipt
    }

    static func block(_ body: @escaping @Sendable () async -> Void) {
        let gate = Thread.Gate()
        Task.detached {
            await body()
            gate.open()
        }
        gate.wait()
    }

    static func produce(producers: Int, calls: Int, into sinks: [Sink]) async {
        await withTaskGroup(of: Void.self) { group in
            for index in 0..<producers {
                let sink = sinks[index % sinks.count]
                group.addTask {
                    for _ in 0..<calls { await sink.touch() }
                }
            }
        }
    }
}
