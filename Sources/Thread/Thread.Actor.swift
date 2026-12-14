public import Either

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

extension Thread.Actor {

    nonisolated public func run<T: Sendable>(
        _ operation: @Sendable (isolated Thread.Actor) -> T
    ) async throws(Thread.Actor.Error) -> T {
        guard executor.hold() else { throw .shutdown }
        return await perform(operation)
    }

    @_disfavoredOverload
    nonisolated public func run<T: Sendable, E: Swift.Error>(
        _ operation: @Sendable (isolated Thread.Actor) throws(E) -> T
    ) async throws(Either<Thread.Actor.Error, E>) -> T {
        guard executor.hold() else { throw .left(.shutdown) }
        switch await perform(operation) {
        case .success(let value):
            return value

        case .failure(let error):
            throw .right(error)
        }
    }

    private func perform<T: Sendable>(
        _ operation: @Sendable (isolated Thread.Actor) -> T
    ) -> T {
        executor.release()
        return operation(self)
    }

    private func perform<T: Sendable, E: Swift.Error>(
        _ operation: @Sendable (isolated Thread.Actor) throws(E) -> T
    ) -> Result<T, E> {
        executor.release()
        return Result { () throws(E) -> T in try operation(self) }
    }
}
