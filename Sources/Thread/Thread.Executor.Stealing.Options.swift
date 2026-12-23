public import Kernel_Thread

extension Thread.Executor.Stealing {

    @frozen public struct Options {

        public var count: Kernel.Thread.Count

        public var override: Thread.Executor.Override

        public var thread: Kernel.Thread.Spawn.Options

        public init(
            count: Kernel.Thread.Count? = nil,
            override: Thread.Executor.Override = .ignored,
            thread: Kernel.Thread.Spawn.Options = .init()
        ) {
            self.count = count ?? Self.available
            self.override = override
            self.thread = thread
        }
    }
}

extension Thread.Executor.Stealing.Options: Swift.Equatable {}
extension Thread.Executor.Stealing.Options: Swift.Hashable {}

extension Thread.Executor.Stealing.Options {

    private static let available: Kernel.Thread.Count = .available
}
