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
            #if os(Windows)
                self.donated = .init(name: "Thread.Executor.Main", message: .init())
            #elseif !(os(macOS) || os(iOS) || os(tvOS) || os(watchOS) || os(visionOS))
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

extension Thread.Executor.Main {

    public func enqueue<Kept: _Concurrency.Clock>(
        _ job: consuming ExecutorJob,
        after delay: Kept.Duration,
        tolerance: Kept.Duration? = nil,
        clock: Kept
    ) {
        schedule(UnownedJob(job), at: .init(after: delay, clock: clock), tolerance: Thread.Executor.Timed.Instant.tolerance(tolerance))
    }

    public func enqueue<Kept: _Concurrency.Clock>(
        _ job: consuming ExecutorJob,
        at instant: Kept.Instant,
        tolerance: Kept.Duration? = nil,
        clock: Kept
    ) {
        schedule(UnownedJob(job), at: .init(at: instant, clock: clock), tolerance: Thread.Executor.Timed.Instant.tolerance(tolerance))
    }

    private func schedule(_ job: UnownedJob, at instant: Thread.Executor.Timed.Instant, tolerance: Swift.Duration) {
        hops.record()
        #if os(macOS) || os(iOS) || os(tvOS) || os(watchOS) || os(visionOS)
            let run: @Sendable () -> Void = {
                unsafe job.runSynchronously(on: self.asUnownedSerialExecutor())
            }
            let delay = instant.delay
            let (seconds, attoseconds) = delay.components
            let nanoseconds = Int(clamping: seconds) &* 1_000_000_000 &+ Int(attoseconds / 1_000_000_000)
            switch instant {
            case .suspending:
                DispatchQueue.main.asyncAfter(deadline: .now() + .nanoseconds(nanoseconds), execute: run)

            case .continuous:
                DispatchQueue.main.asyncAfter(wallDeadline: .now() + .nanoseconds(nanoseconds), execute: run)
            }
        #else
            donated.schedule(job, at: instant, tolerance: tolerance)
        #endif
    }
}

#if !(os(macOS) || os(iOS) || os(tvOS) || os(watchOS) || os(visionOS))
    extension Thread.Executor.Main {

        public func run() throws(Thread.Executor.Error) {
            try run(until: { false })
        }

        public func run(until condition: () -> Bool) throws(Thread.Executor.Error) {
            try unsafe donated.run(until: condition, as: asUnownedSerialExecutor())
        }

        public func stop() {
            donated.stop()
        }

        public func shutdown() {
            unsafe donated.shutdown(as: asUnownedSerialExecutor())
        }

        public var runtime: Executor.Runtime {
            donated.runtime
        }

        public var timed: Thread.Executor.Timed.Count {
            donated.timed
        }
    }

    extension Thread.Executor.Main {

        public func isIsolatingCurrentContext() -> Bool? {
            donated.isIsolating
        }

        public func checkIsolated() {
            guard isIsolatingCurrentContext() == true else {
                preconditionFailure(
                    "Thread.Executor.Main: expected current thread to be the thread that runs the executor"
                )
            }
        }
    }
#endif
