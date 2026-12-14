import Executor

extension Thread.Executor {

    public final class Cooperative: SerialExecutor, Sendable {
        public let hops = Executor::Executor.Hop.Count()

        private let donated: Donated

        public init() {
            self.donated = .init(name: "Thread.Executor.Cooperative")
        }
    }
}

extension Thread.Executor.Cooperative {
    public func enqueue(_ job: consuming ExecutorJob) {
        enqueue(UnownedJob(job))
    }

    public func enqueue(_ job: UnownedJob) {
        hops.record()
        donated.push(job)
    }

    public func asUnownedSerialExecutor() -> UnownedSerialExecutor {
        unsafe UnownedSerialExecutor(ordinary: self)
    }
}

extension Thread.Executor.Cooperative {

    public func run() {
        run(until: { false })
    }

    public func run(until condition: () -> Bool) {
        donated.run(until: condition, as: self)
    }

    public func stop() {
        donated.stop()
    }

    public func shutdown() {
        donated.shutdown(as: self)
    }

    public var runtime: Executor.Runtime {
        donated.runtime
    }
}

extension Thread.Executor.Cooperative {

    public func isIsolatingCurrentContext() -> Bool? {
        donated.isIsolating(self)
    }

    // swift-linter:disable:next compound identifier
    // REASON: witness of SerialExecutor.checkIsolated(), a requirement of the standard library.
    public func checkIsolated() {
        guard isIsolatingCurrentContext() == true else {
            preconditionFailure(
                "Thread.Executor.Cooperative: expected current thread to be the thread that runs the executor"
            )
        }
    }
}
