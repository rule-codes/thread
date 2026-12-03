public import Thread_Executor

extension Kernel.Thread {

    public actor Actor {

        /// The executor this actor runs on. Nonisolated, so that code outside the actor can read it without a hop:
        /// to share it with another actor, or to ask whether the current thread is its thread.
        nonisolated public let executor: Kernel.Thread.Executor

        public init(executor: Kernel.Thread.Executor) {
            self.executor = executor
        }
    }
}

extension Kernel.Thread.Actor {

    nonisolated public var unownedExecutor: UnownedSerialExecutor {
        unsafe executor.asUnownedSerialExecutor()
    }
}
