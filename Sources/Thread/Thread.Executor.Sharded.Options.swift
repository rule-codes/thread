public import Kernel_Thread

extension Thread.Executor.Sharded {

    @frozen public struct Options: Sendable {

        public var count: POSIX.Kernel.Thread.Count

        public var override: Thread.Executor.Override

        public init(
            count: POSIX.Kernel.Thread.Count? = nil,
            override: Thread.Executor.Override = .ignored
        ) {
            self.count =
                count
                ?? POSIX.Kernel.Thread.Count.min(
                    Self.defaultCount,
                    POSIX.Kernel.Thread.Count(CPU.Logical.count.underlying)
                )
            self.override = override
        }
    }
}

extension Thread.Executor.Sharded.Options {

    private static let defaultCount: POSIX.Kernel.Thread.Count = 4
}
