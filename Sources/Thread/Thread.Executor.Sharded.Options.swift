extension Thread.Executor.Sharded {

    @frozen public struct Options: Sendable {

        public var count: Kernel.Thread.Count

        public var priority: Thread.Executor.Priority

        public init(
            count: Kernel.Thread.Count? = nil,
            priority: Thread.Executor.Priority = .ignored
        ) {
            self.count =
                count
                ?? Kernel.Thread.Count.min(
                    Self.defaultCount,
                    Kernel.Thread.Count(CPU.Logical.count.underlying)
                )
            self.priority = priority
        }
    }
}

extension Thread.Executor.Sharded.Options {

    private static let defaultCount: Kernel.Thread.Count = 4
}
