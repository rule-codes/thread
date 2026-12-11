extension Thread.Semaphore.Run {

    @frozen public struct Timeout: Sendable {
        @usableFromInline
        let semaphore: Thread.Semaphore

        @usableFromInline
        let duration: Swift.Duration

        @usableFromInline
        init(semaphore: Thread.Semaphore, duration: Swift.Duration) {
            self.semaphore = semaphore
            self.duration = duration
        }
    }

    public func timeout(_ duration: Swift.Duration) -> Timeout {
        Timeout(semaphore: semaphore, duration: duration)
    }
}

extension Thread.Semaphore.Run.Timeout {

    @inlinable
    public func callAsFunction<T: Sendable>(
        _ body: @Sendable () -> T
    ) throws(Thread.Semaphore.Error) -> T? {
        guard try semaphore._acquire(timeout: duration) else {
            return nil
        }
        defer { semaphore._release() }
        return body()
    }
}
