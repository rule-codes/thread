internal import Clock_Concurrency

extension Thread.Pool.Lifecycle {

    struct Timer: Sendable {
        let generation: UInt64
        var until: Clock.`Any`<Swift.Duration>.Instant
        let task: Task<Void, Never>
    }
}
