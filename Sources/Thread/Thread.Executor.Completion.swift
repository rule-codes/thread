public import Kernel_Completion
import Synchronization

#if os(Windows)
    import Kernel_Thread
#else
    public import Kernel_Thread
#endif

extension Thread.Executor {

    public final class Completion: SerialExecutor, TaskExecutor {
        public let hops = Executor::Executor.Hop.Count()

        package let loop: Loop
        private let handle: Thread.Executor.Handle

        public init(
            kernel: consuming sending Kernel.Completion,
            maxCompletionsPerPoll: Cardinal = 256,
            thread: Kernel.Thread.Spawn.Options = .init(),
            tick: sending @escaping (((Span<Kernel.Completion.Event>) -> Void) throws(Kernel.Completion.Error) -> Void) -> Outcome
        ) {
            self.loop = Loop(kernel: consume kernel)
            self.handle = Thread.Executor.Handle()
            let owner = Loop.Owner(
                loop: loop,
                executor: self,
                maxCompletionsPerPoll: maxCompletionsPerPoll,
                tick: tick
            )
            handle.keep(Kernel.Thread.trap(thread.named("completion"), owner) { owner in owner.run() })
        }

        deinit {
            handle.detach()
            loop.end()
        }
    }
}

extension Thread.Executor.Completion {
    public func enqueue(_ job: consuming ExecutorJob) {
        enqueue(UnownedJob(job))
    }

    public func enqueue(_ job: UnownedJob) {
        hops.record()

        guard Thread.Executor.holding(loop, { loop.push(job) }) else {
            preconditionFailure(
                "Thread.Executor.Completion.enqueue(_:) after shutdown() closed its inbox: the job cannot run on the executor's thread"
            )
        }
    }

    package func wake() {
        loop.wake()
    }

    public func asUnownedSerialExecutor() -> UnownedSerialExecutor {
        unsafe UnownedSerialExecutor(ordinary: self)
    }

    public var timed: Thread.Executor.Timed.Count { loop.count }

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

    func schedule(_ job: UnownedJob, at instant: Thread.Executor.Timed.Instant, tolerance: Swift.Duration) {
        hops.record()
        guard Thread.Executor.holding(loop, { loop.schedule(job, at: instant, tolerance: tolerance) }) else {
            preconditionFailure(
                "Thread.Executor.Completion.enqueue(_:at:tolerance:clock:) after shutdown() closed its inbox: the job cannot run on the executor's thread"
            )
        }
    }
}

extension Thread.Executor.Completion {

    public func isIsolatingCurrentContext() -> Bool? {
        if loop.exited.isSet { return nil }
        return Thread.Executor.Current.slot.value === loop
    }

    public func checkIsolated() {
        guard isIsolatingCurrentContext() == true else {
            preconditionFailure(
                "Thread.Executor.Completion: expected current thread to be the executor's thread"
            )
        }
    }
}

extension Thread.Executor.Completion {
    public func asUnownedTaskExecutor() -> UnownedTaskExecutor {
        unsafe UnownedTaskExecutor(ordinary: self)
    }
}

extension Thread.Executor.Completion {

    public func kernel<Value, Failure: Swift.Error>(
        _ body: (borrowing Kernel.Completion) throws(Failure) -> sending Value
    ) throws(Failure) -> sending Value? {
        guard isIsolatingCurrentContext() == true else { return nil }
        return try loop.source.withLock { source throws(Failure) in try body(source.kernel) }
    }
}

extension Thread.Executor.Completion {

    public var runtime: Executor.Runtime {
        if loop.exited.isSet { return .terminated }
        return loop.shutdown.isSet ? .draining : .running
    }
}

extension Thread.Executor.Completion {

    public func shutdown() {
        loop.end()
        handle.join()
    }
}
