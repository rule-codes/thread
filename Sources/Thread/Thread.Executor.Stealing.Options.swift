public import Kernel_Thread

extension Thread.Executor.Stealing {

    @frozen public struct Options: Sendable {

        public var count: POSIX.Kernel.Thread.Count

        public var override: Thread.Executor.Override

        public init(
            count: POSIX.Kernel.Thread.Count? = nil,
            override: Thread.Executor.Override = .ignored
        ) {
            self.count = count ?? .available
            self.override = override
        }
    }
}
