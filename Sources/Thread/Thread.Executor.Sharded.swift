import CPU
import Index
public import Kernel_Thread
import Ordinal
import Synchronization
import Tagged

extension Thread.Executor {

    public final class Sharded: Sendable {

        internal let executors: [Thread.Executor]
        public let count: POSIX.Kernel.Thread.Count

        private let cursor: CPU.Cache.Padded<Atomic<Index<POSIX.Kernel.Thread>>>

        public init(_ options: Options = .init()) {
            self.count = options.count
            let override = options.override
            self.executors = Array(count: options.count) { _ in
                Thread.Executor(override: override)
            }
            self.cursor = .init(Atomic<Index<POSIX.Kernel.Thread>>(.zero))
        }
    }
}

extension Thread.Executor.Sharded {

    public func next() -> Thread.Executor {
        executors[cursor.value.advance(within: count)]
    }

    public func executor(at index: Index<POSIX.Kernel.Thread>) -> Thread.Executor {
        executors[index % count]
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
                "Thread.Executor.Sharded: current thread is not a shard thread"
            )
        }
    }

    public func shutdown() {
        for executor in executors {
            executor.shutdown()
        }
    }
}

extension Thread.Executor.Sharded {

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
