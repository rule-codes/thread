#if Event && Completion
    import Benchmark
    import Benchmark_Clock
    import Thread

    enum Measure {}

    extension Measure {

        static func run(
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
    }
#endif
