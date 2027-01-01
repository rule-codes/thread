internal import Synchronization

extension Thread.Pool {

    final class Request<T: ~Copyable, E: Swift.Error>: Sendable {
        // SAFETY: the operation is taken once, by the one task that start(on:) makes, and the lock is held only to move it out.
        private let operation: Mutex<(() throws(E) -> T)?>

        // SAFETY: the running task holds the lock while the operation makes its outcome, and the requester that task resumes afterwards takes the outcome out; nobody waits for the lock.
        private let published = Mutex<Thread.Pool.Outcome<T, E>?>(nil)

        init(_ operation: sending @escaping () throws(E) -> T) {
            self.operation = Mutex(operation)
        }
    }
}

extension Thread.Pool.Request where T: ~Copyable {

    func outcome() -> sending Thread.Pool.Outcome<T, E>? {
        published.withLock { $0.take() }
    }

    private func execute() {
        published.withLock { published in
            guard let operation = operation.withLock({ $0.take() }) else {
                preconditionFailure("Thread-pool operation was already taken")
            }
            do throws(E) {
                published = .success(try operation())
            } catch {
                published = .failure(error)
            }
        }
    }
}

extension Thread.Pool.Request: Thread.Pool.Work where T: ~Copyable {

    func start(on pool: Thread.Pool) {
        // swift-linter:disable:next discarded task
        // REASON: the operation runs on the pool's thread past a timeout or a cancellation, which only stop the wait; Lifecycle counts it until finish(), and shutdown() waits for that count.
        Task<Void, Never>(executorPreference: pool.executors.next()) {
            self.execute()
            let delivery = pool.lifecycle.resolve(ObjectIdentifier(self))
            let next = pool.lifecycle.finish()
            delivery?.end(with: nil)
            next?.start(on: pool)
        }
    }
}
