import Synchronization

extension Thread.Timeout {
    public final class Timer: Sendable {
        let phase: Phase
        let task: Task<Void, Never>

        public init(after limit: Swift.Duration, _ fire: @escaping @Sendable () -> Void) {
            let phase = Phase()
            self.phase = phase
            let relay = Relay(executor: Keeper.shared.executor, delay: limit)
            self.task = Task(executorPreference: relay) {
                if phase.claim(Phase.fired) { fire() }
            }
        }
    }
}

extension Thread.Timeout.Timer {
    @discardableResult
    public func cancel() -> Bool {
        guard phase.claim(Phase.cancelled) else { return false }
        task.cancel()
        return true
    }

    public var fired: Bool { phase.value.load(ordering: .acquiring) == Phase.fired }
}
