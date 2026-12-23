public import Kernel_Thread

extension Thread.Executor.Sharded {

    @frozen public struct Options {

        public var count: Kernel.Thread.Count

        public var override: Thread.Executor.Override

        public var thread: Kernel.Thread.Spawn.Options

        public init(
            count: Kernel.Thread.Count? = nil,
            override: Thread.Executor.Override = .ignored,
            thread: Kernel.Thread.Spawn.Options = .init()
        ) {
            self.count =
                count
                ?? Kernel.Thread.Count.min(
                    Self.defaultCount,
                    Kernel.Thread.Count(CPU.Logical.count.underlying)
                )
            self.override = override
            self.thread = thread
        }
    }
}

extension Thread.Executor.Sharded.Options {

    private static let defaultCount: Kernel.Thread.Count = 4
}

extension Thread.Executor.Sharded.Options: Swift.Equatable {}
extension Thread.Executor.Sharded.Options: Swift.Hashable {}
