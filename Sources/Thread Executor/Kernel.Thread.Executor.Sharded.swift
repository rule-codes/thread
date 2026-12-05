import CPU
import Index
import Ordinal
import Synchronization
import Tagged

extension Kernel.Thread.Executor {

    public final class Sharded: Sendable {

        internal let executors: [Kernel.Thread.Executor]
        public let count: Kernel.Thread.Count

        private let cursor: CPU.Cache.Padded<Atomic<Index<Kernel.Thread>>>

        public init(_ options: Options = .init()) {
            self.count = options.count
            let priority = options.priority
            self.executors = Array(count: options.count) { _ in
                Kernel.Thread.Executor(priority: priority)
            }
            self.cursor = .init(Atomic<Index<Kernel.Thread>>(.zero))
        }
    }
}

extension Kernel.Thread.Executor.Sharded {

    public func next() -> Kernel.Thread.Executor {
        executors[cursor.value.advance(within: count)]
    }

    public func executor(at index: Index<Kernel.Thread>) -> Kernel.Thread.Executor {
        executors[index % count]
    }

    @available(*, deprecated, message: "rewrite: executor(at: Index<Kernel.Thread>(Ordinal(UInt($0))))")
    @_disfavoredOverload
    public func executor(at index: some BinaryInteger) -> Kernel.Thread.Executor {
        executors[Int(index) % executors.count]
    }

    public func isIsolatingCurrentContext() -> Bool? {
        for executor in executors {
            if executor.isIsolatingCurrentContext() == true { return true }
        }
        return false
    }

    // swift-linter:disable:next compound identifier
    // REASON: the same check as SerialExecutor.checkIsolated(), the standard library's name, which each shard implements; the pool keeps the name so that it reads as its shards do.
    public func checkIsolated() {
        guard isIsolatingCurrentContext() == true else {
            preconditionFailure(
                "Kernel.Thread.Executor.Sharded: current thread is not a shard thread"
            )
        }
    }

    public func shutdown() {
        for executor in executors {
            executor.shutdown()
        }
    }
}

extension Kernel.Thread.Executor.Sharded {

    public var runtime: Executor.Runtime {
        let states = executors.map(\.runtime)
        if states.contains(.running) { return .running }
        if states.contains(.draining) { return .draining }
        return .terminated
    }

    public var affinities: [Executor.Affinity] {
        let total = executors.count
        return (0..<total).map { Executor.Affinity(index: Ordinal(UInt($0)), count: Cardinal(UInt(total))) }
    }
}
