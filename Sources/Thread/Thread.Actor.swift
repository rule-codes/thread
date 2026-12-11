extension Thread {

    public actor Actor {

        nonisolated public let executor: Thread.Executor

        public init(executor: Thread.Executor) {
            self.executor = executor
        }
    }
}

extension Thread.Actor {

    nonisolated public var unownedExecutor: UnownedSerialExecutor {
        unsafe executor.asUnownedSerialExecutor()
    }
}
