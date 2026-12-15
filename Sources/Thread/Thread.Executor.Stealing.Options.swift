public import Kernel_Thread

extension Thread.Executor.Stealing {

    @frozen public struct Options: Sendable {

        public var count: Kernel.Thread.Count

        public var override: Thread.Executor.Override

        public init(
            count: Kernel.Thread.Count? = nil,
            override: Thread.Executor.Override = .ignored
        ) {
            self.count = count ?? .available
            self.override = override
        }
    }
}
