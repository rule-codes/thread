extension Thread.Semaphore.Run {

    @frozen public struct Cancellable: Sendable {
        @usableFromInline
        let semaphore: Thread.Semaphore

        @usableFromInline
        let token: Thread.Semaphore.Cancellation

        @usableFromInline
        var interval: Swift.Duration

        @usableFromInline
        init(semaphore: Thread.Semaphore, token: Thread.Semaphore.Cancellation) {
            self.semaphore = semaphore
            self.token = token
            self.interval = .milliseconds(10)
        }
    }

    public func cancellable(_ token: Thread.Semaphore.Cancellation) -> Cancellable {
        Cancellable(semaphore: semaphore, token: token)
    }
}

extension Thread.Semaphore.Run.Cancellable {
    @usableFromInline
    static let minimum: Swift.Duration = .milliseconds(1)

    public func poll(_ interval: Swift.Duration) -> Self {
        var copy = self
        copy.interval = max(interval, Self.minimum)
        return copy
    }

    @inlinable
    public func callAsFunction<T: Sendable>(
        _ body: @Sendable () -> T
    ) throws(Thread.Semaphore.Error) -> T {
        try semaphore._acquire(cancellation: token, poll: interval)
        defer { semaphore._release() }

        let result = body()

        if token.isCancelled {
            throw .cancelled
        }
        return result
    }
}
