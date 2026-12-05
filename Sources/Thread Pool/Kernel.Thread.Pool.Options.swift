public import Cardinal
public import Clock_Concurrency

extension Kernel.Thread.Pool {

    public struct Options: Sendable {

        public var workers: Kernel.Thread.Count?

        public let admitted: Cardinal

        public let queued: Cardinal

        /// The clock a timeout of `run(timeout:_:)` is measured and waited on.
        public let clock: Clock.`Any`<Swift.Duration>

        public init(
            workers: Kernel.Thread.Count? = nil,
            admitted: Cardinal = Cardinal(256),
            queued: Cardinal = Cardinal(256),
            clock: Clock.`Any`<Swift.Duration> = Clock.`Any`(ContinuousClock())
        ) {
            precondition(admitted > .zero, "Thread-pool admission must be positive")
            let capacity = admitted.add.saturating(queued)
            precondition(capacity <= Cardinal(UInt(Int.max)), "Thread-pool capacity must fit Int")
            self.workers = workers
            self.admitted = admitted
            self.queued = queued
            self.clock = clock
        }
    }
}
