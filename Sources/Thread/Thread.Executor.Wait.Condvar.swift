internal import Synchronizer

extension Thread.Executor.Wait {

    public final class Condvar: Sendable {
        // swift-linter:disable:next lock without reason
        // REASON: the condition variable is the lock a loop sleeps on; its waits and wakes are the only use, and a loop takes it only on its way to sleep or to wake.
        internal let sync: Synchronizer.Blocking<1>

        public init() {
            self.sync = .init()
        }
    }
}

extension Thread.Executor.Wait.Condvar {

    public func withLock<R, E: Swift.Error>(
        _ body: () throws(E) -> R
    ) throws(E) -> R {
        try sync.synchronize(body)
    }

    public func wait() {
        sync.wait()
    }

    public func wait(timeout: Swift.Duration) -> Bool {
        sync.wait(timeout: timeout)
    }

    public func wait(until deadline: Clock.Continuous.Deadline) -> Bool {
        sync.wait(until: deadline)
    }
}
