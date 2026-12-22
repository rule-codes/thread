internal import Synchronization

extension Thread.Pool {

    final class Request<T: ~Copyable, E: Swift.Error>: Sendable {
        // SAFETY: the operation is taken once, by the one task that start(on:) makes, and the lock is held only to move it out.
        private let operation: Mutex<(() throws(E) -> T)?>

        // SAFETY: the running task writes the outcome once, before it resumes the requester under the lifecycle's lock; only a requester resumed by that task reads it, so no two contexts reach it at once.
        nonisolated(unsafe) private var published: Thread.Pool.Outcome<T, E>?

        init(_ operation: sending @escaping () throws(E) -> T) {
            self.operation = Mutex(operation)
            unsafe self.published = nil
        }
    }
}

extension Thread.Pool.Request where T: ~Copyable {

    func outcome() -> sending Thread.Pool.Outcome<T, E>? {
        unsafe published.take()
    }

    private func execute() {
        guard let operation = operation.withLock({ $0.take() }) else {
            preconditionFailure("Thread-pool operation was already taken")
        }
        do throws(E) {
            unsafe published = .success(try operation())
        } catch {
            unsafe published = .failure(error)
        }
    }
}

extension Thread.Pool.Request: Thread.Pool.Work where T: ~Copyable {

    func start(on pool: Thread.Pool) {
        // swift-linter:disable:next discarded task
        // REASON: the operation runs on the pool's thread past a timeout or a cancellation, which only stop the wait; Lifecycle counts it until finish(), and shutdown() waits for that count.
        Task<Void, Never>(executorPreference: pool.executors.next()) {
            self.execute()
            pool.lifecycle.resolve(ObjectIdentifier(self))?.resume(returning: nil)
            pool.lifecycle.finish()?.start(on: pool)
        }
    }
}
