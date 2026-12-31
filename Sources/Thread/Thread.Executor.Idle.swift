import Kernel_Memory_Allocation_Collect

extension Thread.Executor {

    struct Idle: Sendable {
        let period: Swift.Duration
        let reclaim: @Sendable () -> Void

        init(
            period: Swift.Duration = .seconds(1),
            reclaim: @escaping @Sendable () -> Void = { Memory.Allocation.collect() }
        ) {
            self.period = period
            self.reclaim = reclaim
        }
    }
}
