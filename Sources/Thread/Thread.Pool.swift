internal import Cardinal
internal import Clock_Concurrency
public import Either
internal import Ownership

extension Thread {

    @frozen public struct Pool {
        let executors: Thread.Executor.Sharded
        let lifecycle: Thread.Pool.Lifecycle

        public init(_ options: Options = .init()) {
            let admitted = Int(clamping: options.admitted)
            let maximum = Int(clamping: options.admitted.add.saturating(options.queued))
            self.executors = Thread.Executor.Sharded(.init(count: options.workers, thread: options.thread.named("pool")))
            self.lifecycle = Thread.Pool.Lifecycle(admitted: admitted, maximum: maximum, clock: options.clock)
        }
    }
}

extension Thread.Pool {

    public static let shared: Thread.Pool = .init()
}

extension Thread.Pool {

    public func shutdown() {
        let deliveries = lifecycle.close()
        for element in deliveries { element.resume(returning: .shutdown) }
        lifecycle.wait()
        executors.shutdown()
    }
}

extension Thread.Pool {

    nonisolated(nonsending)
        public func run<T: ~Copyable>(
            timeout: Swift.Duration? = nil,
            _ operation: sending @escaping () -> T
        ) async throws(Thread.Pool.Error) -> sending T
    {
        let deadline = lifecycle.deadline(after: timeout)
        try lifecycle.reserve()
        let outcome: Thread.Pool.Outcome<T, Never> = try await submit(deadline: deadline, operation)
        switch consume outcome {
        case .success(let result):
            return result
        }
    }

    @_disfavoredOverload
    nonisolated(nonsending)
        public func run<T: ~Copyable, E: Swift.Error>(
            timeout: Swift.Duration? = nil,
            _ operation: sending @escaping () throws(E) -> T
        ) async throws(Either<Thread.Pool.Error, E>) -> sending T
    {
        let outcome: Thread.Pool.Outcome<T, E>
        do throws(Thread.Pool.Error) {
            let deadline = lifecycle.deadline(after: timeout)
            try lifecycle.reserve()
            outcome = try await submit(deadline: deadline, operation)
        } catch {
            throw .left(error)
        }
        switch consume outcome {
        case .success(let result):
            return result

        case .failure(let error):
            throw .right(error)
        }
    }

    nonisolated(nonsending) private
        func submit<T: ~Copyable, E: Swift.Error>(
            deadline: Clock.`Any`<Swift.Duration>.Instant?,
            _ operation: sending @escaping () throws(E) -> T
        ) async throws(Thread.Pool.Error) -> sending Thread.Pool.Outcome<T, E>
    {
        let request = Thread.Pool.Request(operation)
        let id = ObjectIdentifier(request)

        let failure: Thread.Pool.Error? = await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                let delivery = Thread.Pool.Lifecycle.Delivery(
                    continuation: continuation,
                    work: request,
                    deadline: deadline
                )
                if lifecycle.submit(id, delivery, cancelled: Task.isCancelled) {
                    request.start(on: self)
                }
                if Task.isCancelled {
                    lifecycle.resolve(id)?.resume(returning: .cancelled)
                }
            }
        } onCancel: {
            lifecycle.resolve(id)?.resume(returning: .cancelled)
        }

        if let failure {
            throw failure
        }
        guard let outcome = request.outcome() else {
            preconditionFailure("Thread-pool completion did not publish an outcome")
        }
        return outcome
    }
}
