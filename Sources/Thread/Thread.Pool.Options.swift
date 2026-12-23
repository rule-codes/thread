public import Cardinal
public import Clock_Concurrency
public import Kernel_Thread

extension Thread.Pool {

    @frozen public struct Options {

        public var workers: Kernel.Thread.Count?

        public let admitted: Cardinal

        public let queued: Cardinal

        public let clock: Clock.`Any`<Swift.Duration>

        public var thread: Kernel.Thread.Spawn.Options

        public init(
            workers: Kernel.Thread.Count? = nil,
            admitted: Cardinal = Cardinal(256),
            queued: Cardinal = Cardinal(256),
            clock: Clock.`Any`<Swift.Duration> = Clock.`Any`(ContinuousClock()),
            thread: Kernel.Thread.Spawn.Options = .init()
        ) {
            precondition(admitted > .zero, "Thread-pool admission must be positive")
            let capacity = admitted.add.saturating(queued)
            precondition(capacity <= Cardinal(UInt(Int.max)), "Thread-pool capacity must fit Int")
            self.workers = workers
            self.admitted = admitted
            self.queued = queued
            self.clock = clock
            self.thread = thread
        }
    }
}
