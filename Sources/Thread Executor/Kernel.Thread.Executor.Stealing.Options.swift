extension Kernel.Thread.Executor.Stealing {

    public struct Options: Sendable {

        public var count: Kernel.Thread.Count

        public var priority: Kernel.Thread.Executor.Priority

        public init(
            count: Kernel.Thread.Count? = nil,
            priority: Kernel.Thread.Executor.Priority = .ignored
        ) {
            self.count =
                count
                ?? Kernel.Thread.Count.min(
                    Self.defaultCount,
                    Kernel.Thread.Count(Int(CPU.Logical.count))
                )
            self.priority = priority
        }
    }
}

extension Kernel.Thread.Executor.Stealing.Options {

    @available(*, deprecated, message: "rewrite: .init(count: $0, priority: $1 ? .tracked : .ignored)")
    @_disfavoredOverload
    public init(
        count: Kernel.Thread.Count? = nil,
        priorityTracking: Bool = false
    ) {
        self.init(count: count, priority: priorityTracking ? .tracked : .ignored)
    }

    @available(*, deprecated, message: "rewrite: priority == .tracked")
    public var priorityTracking: Bool {
        get { priority == .tracked }
        set { priority = newValue ? .tracked : .ignored }
    }

    private static let defaultCount: Kernel.Thread.Count = 4
}
