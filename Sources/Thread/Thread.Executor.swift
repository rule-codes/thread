import Kernel_Thread
import Synchronization

extension Thread {

    // swift-linter:disable:next unchecked sendable without reason
    // REASON: loop is let and its inbox is lock-free; threadHandle is written in init before the executor is shared, then taken only while the lock of loop.inbox.wait is held, or in deinit, when no other reference is left.
    public final class Executor: SerialExecutor, TaskExecutor, @unchecked Sendable {
        public let hops = Executor::Executor.Hop.Count()

        let loop: Loop
        private var threadHandle: POSIX.Kernel.Thread.Handle?

        public init(mode: Mode = .serial, override: Override = .ignored) {
            let loop = Loop(mode: mode, followsOverride: override == .tracked)
            self.loop = loop
            self.threadHandle = nil
            loop.executor = self
            self.threadHandle = unsafe POSIX.Kernel.Thread.trap(
                Ownership.Retained<Thread.Executor.Loop>(loop)
            ) { retained in
                retained.consume().run()
            }
        }

        deinit {
            guard let handle = threadHandle.take() else { return }
            loop.end()

            #if os(Windows)
                handle.detach()
            #else
                do throws(POSIX.Kernel.Thread.Error) {
                    try handle.detach()
                } catch {
                }
            #endif
        }
    }
}

extension Thread.Executor {
    public func enqueue(_ job: UnownedJob) {
        hops.record()

        guard loop.inbox.push(job) else {
            preconditionFailure(
                "Thread.Executor.enqueue(_:) after shutdown() closed its inbox: the job cannot run on the executor's thread"
            )
        }
    }

    public func asUnownedSerialExecutor() -> UnownedSerialExecutor {
        unsafe UnownedSerialExecutor(ordinary: self)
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

    // swift-linter:disable:next compound identifier
    // REASON: witness of SerialExecutor.checkIsolated(), a requirement of the standard library.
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
        guard loop.schedule(job, at: instant, tolerance: tolerance) else {
            preconditionFailure(
                "Thread.Executor.enqueue(_:at:tolerance:clock:) after shutdown() closed its inbox: the job cannot run on the executor's thread"
            )
        }
    }
}

extension Thread.Executor {

    public func shutdown() {
        var taken: POSIX.Kernel.Thread.Handle? = nil
        loop.inbox.wait.withLock { taken = threadHandle.take() }
        guard let handle = taken else { return }

        loop.end()

        if handle.isCurrent {

            #if os(Windows)
                handle.detach()
            #else
                do throws(POSIX.Kernel.Thread.Error) {
                    try handle.detach()
                } catch {
                }
            #endif
        } else {

            do throws(POSIX.Kernel.Thread.Error) {
                try handle.join()
            } catch {
            }
        }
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
                let qos = Darwin.Kernel.Thread.QoS(priority: UInt32(job.priority.rawValue))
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
                let qos = Darwin.Kernel.Thread.QoS(priority: UInt32(job.priority.rawValue))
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
        loop.holds.add(1, ordering: .sequentiallyConsistent)
        atomicMemoryFence(ordering: .sequentiallyConsistent)
        guard !loop.shutdown.isSet else {
            release()
            return false
        }
        return true
    }

    func release() {
        if loop.holds.subtract(1, ordering: .sequentiallyConsistent).newValue == 0 {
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
