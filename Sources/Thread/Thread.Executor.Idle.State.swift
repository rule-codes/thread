import Executor

extension Thread.Executor.Idle {

    struct State {
        private(set) var hasRun = false
        private(set) var due: Clock.Continuous.Deadline = .never
    }
}

extension Thread.Executor.Idle.State {

    mutating func ran() {
        hasRun = true
        due = .never
    }

    mutating func isOver(at now: Clock.Continuous.Instant, after period: Swift.Duration) -> Bool {
        if due == .never { due = .after(period, from: now) }
        guard due.hasExpired(at: now) else { return false }
        hasRun = false
        due = .never
        return true
    }
}
