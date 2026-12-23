import CPU
import Index
public import Kernel_Thread
import Ordinal
import Synchronization
import Tagged

extension Thread.Executor {

    public final class Sharded: Sendable {

        internal let executors: [Thread.Executor]
        public let count: Kernel.Thread.Count

        private let cursor: CPU.Cache.Padded<Atomic<Index<Kernel.Thread>>>

        public init(_ options: Options = .init()) {
            self.count = options.count
            let override = options.override
            let thread = options.thread.named("sharded")
            self.executors = Array(count: options.count) { position in
                Thread.Executor(override: override, thread: thread.numbered(position))
            }
            self.cursor = .init(Atomic<Index<Kernel.Thread>>(.zero))
        }
    }
}

extension Thread.Executor.Sharded {

    public func next() -> Thread.Executor {
        executors[cursor.value.advance(within: count)]
    }

    public func executor(at index: Index<Kernel.Thread>) -> Thread.Executor {
        executors[index % count]
    }

    public func isIsolatingCurrentContext() -> Bool? {
        for executor in executors {
            if executor.isIsolatingCurrentContext() == true { return true }
        }
        return false
    }

    public func check() {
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
        var draining = false
        for executor in executors {
            switch executor.runtime {
            case .running: return .running
            case .draining: draining = true
            case .terminated: continue
            }
        }
        return draining ? .draining : .terminated
    }

    public var affinities: [Executor.Affinity] {
        let total = executors.count
        return (0..<total).map { Executor.Affinity(index: Ordinal(UInt($0)), count: Cardinal(UInt(total))) }
    }
}
