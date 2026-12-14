import Executor
#if os(macOS) || os(iOS) || os(tvOS) || os(watchOS) || os(visionOS)
    import Dispatch
#endif

extension Thread.Executor {

    public final class Main: SerialExecutor, Sendable {
        public let hops = Executor::Executor.Hop.Count()

        #if !(os(macOS) || os(iOS) || os(tvOS) || os(watchOS) || os(visionOS))
            private let donated: Donated
        #endif

        private init() {
            #if !(os(macOS) || os(iOS) || os(tvOS) || os(watchOS) || os(visionOS))
                self.donated = .init(name: "Thread.Executor.Main")
            #endif
        }
    }
}

extension Thread.Executor.Main {

    public static let shared: Thread.Executor.Main = .init()
}

extension Thread.Executor.Main {
    public func enqueue(_ job: consuming ExecutorJob) {
        hops.record()
        let unowned = UnownedJob(job)
        #if os(macOS) || os(iOS) || os(tvOS) || os(watchOS) || os(visionOS)
            DispatchQueue.main.async {
                unsafe unowned.runSynchronously(
                    on: self.asUnownedSerialExecutor()
                )
            }
        #else
            donated.push(unowned)
        #endif
    }

    public func asUnownedSerialExecutor() -> UnownedSerialExecutor {
        unsafe UnownedSerialExecutor(ordinary: self)
    }
}

#if !(os(macOS) || os(iOS) || os(tvOS) || os(watchOS) || os(visionOS))
    extension Thread.Executor.Main {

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

    extension Thread.Executor.Main {

        public func isIsolatingCurrentContext() -> Bool? {
            donated.isIsolating(self)
        }

        // swift-linter:disable:next compound identifier
        // REASON: witness of SerialExecutor.checkIsolated(), a requirement of the standard library.
        public func checkIsolated() {
            guard isIsolatingCurrentContext() == true else {
                preconditionFailure(
                    "Thread.Executor.Main: expected current thread to be the thread that runs the executor"
                )
            }
        }
    }
#endif
