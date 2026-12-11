extension Thread.Semaphore {

    @frozen public struct Run: Sendable {
        @usableFromInline
        let semaphore: Thread.Semaphore

        @usableFromInline
        init(semaphore: Thread.Semaphore) {
            self.semaphore = semaphore
        }
    }
}

extension Thread.Semaphore {

    public var run: Run { Run(semaphore: self) }
}

extension Thread.Semaphore.Run {

    @inlinable
    public func callAsFunction<T: Sendable>(
        _ body: @Sendable () -> T
    ) throws(Thread.Semaphore.Error) -> T {
        try semaphore._acquire()
        defer { semaphore._release() }
        return body()
    }

    @inlinable
    public func callAsFunction<T: Sendable, E: Swift.Error>(
        _ body: @Sendable () throws(E) -> T
    ) throws(Thread.Semaphore.Error) -> Result<T, E> {
        try semaphore._acquire()
        defer { semaphore._release() }
        do throws(E) {
            return .success(try body())
        } catch {
            return .failure(error)
        }
    }
}
