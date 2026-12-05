extension Kernel.Thread {

    // swift-linter:disable:next unchecked sendable without reason
    // REASON: loop is let and its queue is guarded by loop.wait's lock; threadHandle is written in init before the executor is shared, then read and taken only while that lock is held, or in deinit, when no other reference is left.
    public final class Executor: SerialExecutor, TaskExecutor, @unchecked Sendable {

        let loop: Loop
        private var threadHandle: Kernel.Thread.Handle?

        public init(mode: Mode = .serial, priority: Priority = .ignored) {
            let loop = Loop(mode: mode, priorityTracking: priority == .tracked)
            self.loop = loop
            self.threadHandle = nil
            loop.executor = self
            self.threadHandle = unsafe Kernel.Thread.trap(
                Ownership.Transfer.Retained<Kernel.Thread.Executor.Loop>.Outgoing(loop)
            ) { retained in
                retained.consume().run()
            }
        }

        @available(*, deprecated, message: "rewrite: Kernel.Thread.Executor(mode: $0, priority: $1 ? .tracked : .ignored)")
        @_disfavoredOverload
        public convenience init(mode: Mode = .serial, priorityTracking: Bool = false) {
            self.init(mode: mode, priority: priorityTracking ? .tracked : .ignored)
        }

        /// Ends the thread once its queue is empty, without waiting for it.
        deinit {
            guard let handle = threadHandle.take() else { return }
            loop.end()

            do throws(Kernel.Thread.Error) {
                try handle.detach()
            } catch {
            }
        }
    }
}

extension Kernel.Thread.Executor {
    public func enqueue(_ job: UnownedJob) {

        // WHY: The job may be the last thing that holds this executor: once it is in the queue the thread can run
        // it and this executor can go, so the loop is held here and `self` is not read again.
        let loop = self.loop
        let runInline: Bool = loop.wait.withLock {
            guard !loop.exited else { return true }
            loop.jobs.enqueue(job)
            return false
        }
        if runInline {
            run(job)
        } else {
            loop.wait.wake()
        }
    }

    public func asUnownedSerialExecutor() -> UnownedSerialExecutor {
        unsafe UnownedSerialExecutor(ordinary: self)
    }

    /// Runs a job here, as this executor's mode says.
    func run(_ job: UnownedJob) {
        switch loop.mode {
        case .serial:
            unsafe Self.runJob(
                job,
                onSerial: asUnownedSerialExecutor(),
                priorityTracking: loop.priorityTracking
            )

        case .task:
            unsafe Self.runJob(
                job,
                onTask: asUnownedTaskExecutor(),
                priorityTracking: loop.priorityTracking
            )
        }
    }
}

extension Kernel.Thread.Executor {

    /// Whether this is the executor's thread; nil once `shutdown()` has taken the thread's handle.
    public func isIsolatingCurrentContext() -> Bool? {
        loop.wait.withLock { threadHandle?.isCurrent }
    }

    // swift-linter:disable:next compound identifier
    // REASON: witness of SerialExecutor.checkIsolated(), a requirement of the standard library.
    public func checkIsolated() {
        guard isIsolatingCurrentContext() == true else {
            preconditionFailure(
                "Kernel.Thread.Executor: expected current thread to be the executor's thread"
            )
        }
    }
}

extension Kernel.Thread.Executor {
    public func enqueue(_ job: consuming ExecutorJob) {
        enqueue(UnownedJob(job))
    }
}

extension Kernel.Thread.Executor {

    /// Ends the thread once its queue is empty and waits for it; a second call does nothing.
    public func shutdown() {
        var taken: Kernel.Thread.Handle? = nil
        loop.wait.withLock { taken = threadHandle.take() }
        guard let handle = taken else { return }

        loop.end()

        if handle.isCurrent {

            do throws(Kernel.Thread.Error) {
                try handle.detach()
            } catch {
            }
        } else {

            do throws(Kernel.Thread.Error) {
                try handle.join()
            } catch {
            }
        }
    }
}

extension Kernel.Thread.Executor {

    internal static func runJob(
        _ job: UnownedJob,
        onSerial executor: UnownedSerialExecutor,
        priorityTracking: Bool
    ) {
        #if os(macOS) || os(iOS) || os(tvOS) || os(watchOS) || os(visionOS)
            if priorityTracking,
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
        priorityTracking: Bool
    ) {
        #if os(macOS) || os(iOS) || os(tvOS) || os(watchOS) || os(visionOS)
            if priorityTracking,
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

extension Kernel.Thread.Executor {

    public var runtime: Executor.Runtime {
        loop.wait.withLock {
            if loop.exited { return .terminated }
            if loop.shutdown.isSet { return .draining }
            return .running
        }
    }
}
