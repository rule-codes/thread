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

        private let cursor: CPU.Cache.Padded<Atomic<UInt>>

        public init(_ options: Options = .init()) {
            self.count = options.count
            let override = options.override
            let thread = options.thread.named("sharded")
            self.executors = (0..<UInt(options.count.underlying)).map { position in
                Thread.Executor(override: override, thread: thread.numbered(Index<Kernel.Thread>(Ordinal(position))))
            }
            self.cursor = .init(Atomic<UInt>(0))
        }
    }
}

extension Thread.Executor.Sharded {

    public func next() -> Thread.Executor {
        executor(at: cursor.value.wrappingAdd(1, ordering: .relaxed).oldValue)
    }

    public func executor(at index: Index<Kernel.Thread>) -> Thread.Executor {
        executor(at: UInt(bitPattern: Int(bitPattern: index)))
    }

    private func executor(at turn: UInt) -> Thread.Executor {
        precondition(!executors.isEmpty, "Thread.Executor.Sharded: a pool of no threads has no executor")
        return executors[Int(turn % UInt(executors.count))]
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
        return (0..<total).compactMap { Executor.Affinity(index: Ordinal(UInt($0)), count: Cardinal(UInt(total))) }
    }
}
