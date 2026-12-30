public import Cardinal
public import Clock_Concurrency
public import Kernel_Thread
import Product_Macro

extension Thread.Pool {

    @Memberwise
    @frozen public struct Options {

        public var workers: Kernel.Thread.Count?

        @Default(Cardinal(256))
        public let admitted: Cardinal

        @Default(Cardinal(256))
        public let queued: Cardinal

        @Default(Clock.`Any`(ContinuousClock()))
        public let clock: Clock.`Any`<Swift.Duration>

        public var thread: Kernel.Thread.Spawn.Options = .init()
    }
}
