internal import Clock_Concurrency

extension Thread.Pool.Lifecycle {

    struct Delivery: Sendable {
        let continuation: CheckedContinuation<Thread.Pool.Error?, Never>
        let work: any Thread.Pool.Work
        let deadline: Clock.`Any`<Swift.Duration>.Instant?
    }
}

extension Thread.Pool.Lifecycle.Delivery {

    func end(with failure: Thread.Pool.Error?) {
        continuation.resume(returning: failure)
    }
}
