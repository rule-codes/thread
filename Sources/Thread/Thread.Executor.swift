public import Kernel_Thread
import Synchronization

extension Thread {

    public final class Executor: SerialExecutor, TaskExecutor {
        public let hops = Executor::Executor.Hop.Count()

        let loop: Loop
        private let handle: Handle

        public convenience init(
            mode: Mode = .serial,
            override: Override = .ignored,
            thread: Kernel.Thread.Spawn.Options = .init()
        ) {
            self.init(idle: .init(), mode: mode, override: override, thread: thread)
        }

        init(
            idle: Idle,
            mode: Mode = .serial,
            override: Override = .ignored,
            thread: Kernel.Thread.Spawn.Options = .init()
        ) {
            self.loop = Loop(mode: mode, followsOverride: override == .tracked, idle: idle)
            self.handle = Handle()
            handle.keep(
                Kernel.Thread.trap(thread.named("executor"), Loop.Owner(loop: loop, executor: self)) { owner in
                    owner.run()
                }
            )
        }

        deinit {
            handle.detach()
            loop.end()
        }
    }
}

extension Thread.Executor {
    public func enqueue(_ job: UnownedJob) {
        hops.record()

        guard Thread.Executor.holding(loop, { loop.inbox.push(job) }) else {
            preconditionFailure(
                "Thread.Executor.enqueue(_:) after shutdown() closed its inbox: the job cannot run on the executor's thread"
            )
        }
    }

    public func asUnownedSerialExecutor() -> UnownedSerialExecutor {
        unsafe UnownedSerialExecutor(ordinary: self)
    }

    public func asUnownedTaskExecutor() -> UnownedTaskExecutor {
        unsafe UnownedTaskExecutor(ordinary: self)
    }

    func run(_ job: UnownedJob) {
        switch loop.mode {
        case .serial:
            unsafe Self.runJob(
                job,
                onSerial: asUnownedSerialExecutor(),
                followsOverride: loop.followsOverride
            )

        case .task:
            unsafe Self.runJob(
                job,
                onTask: asUnownedTaskExecutor(),
                followsOverride: loop.followsOverride
            )
        }
    }
}

extension Thread.Executor {

    public func isIsolatingCurrentContext() -> Bool? {
        if loop.exited.isSet { return nil }
        return Thread.Executor.Current.slot.value === loop
    }

    public func checkIsolated() {
        guard isIsolatingCurrentContext() == true else {
            preconditionFailure(
                "Thread.Executor: expected current thread to be the executor's thread"
            )
        }
    }
}

extension Thread.Executor {
    public func enqueue(_ job: consuming ExecutorJob) {
        enqueue(UnownedJob(job))
    }
}

extension Thread.Executor {

    public var timed: Thread.Executor.Timed.Count { loop.timed }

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
                "Thread.Executor.enqueue(_:at:tolerance:clock:) after shutdown() closed its inbox: the job cannot run on the executor's thread"
            )
        }
    }
}

extension Thread.Executor {

    public func shutdown() {
        loop.end()
        handle.join()
    }
}

extension Thread.Executor {

    internal static func runJob(
        _ job: UnownedJob,
        onSerial executor: UnownedSerialExecutor,
        followsOverride: Bool
    ) {
        #if os(macOS) || os(iOS) || os(tvOS) || os(watchOS) || os(visionOS)
            if followsOverride,
                // swift-linter:disable:next raw value access
                // REASON: JobPriority is the standard library's and has no typed conversion; its raw value is
                // the priority that Darwin's QoS initializer maps.
                let qos = Kernel.Thread.QoS(priority: UInt32(job.priority.rawValue))
            {
                qos.withOverride {
                    unsafe job.runSynchronously(on: executor)
                }
            } else {
                unsafe job.runSynchronously(on: executor)
            }
        #else
            unsafe job.runSynchronously(on: executor)
        #endif
    }

    internal static func runJob(
        _ job: UnownedJob,
        onTask executor: UnownedTaskExecutor,
        followsOverride: Bool
    ) {
        #if os(macOS) || os(iOS) || os(tvOS) || os(watchOS) || os(visionOS)
            if followsOverride,
                // swift-linter:disable:next raw value access
                // REASON: JobPriority is the standard library's and has no typed conversion; its raw value is
                // the priority that Darwin's QoS initializer maps.
                let qos = Kernel.Thread.QoS(priority: UInt32(job.priority.rawValue))
            {
                qos.withOverride {
                    unsafe job.runSynchronously(on: executor)
                }
            } else {
                unsafe job.runSynchronously(on: executor)
            }
        #else
            unsafe job.runSynchronously(on: executor)
        #endif
    }
}

extension Thread.Executor {

    func hold() -> Bool {
        loop.holds.wrappingAdd(1, ordering: .sequentiallyConsistent)
        Thread.Executor.fence()
        guard !loop.shutdown.isSet else {
            release()
            return false
        }
        return true
    }

    func release() {
        if loop.holds.wrappingSubtract(1, ordering: .sequentiallyConsistent).newValue == 0 {
            loop.inbox.wake()
        }
    }
}

extension Thread.Executor {

    public var runtime: Executor.Runtime {
        if loop.exited.isSet { return .terminated }
        return loop.shutdown.isSet ? .draining : .running
    }
}
