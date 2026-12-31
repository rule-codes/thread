extension Thread.Executor.Stealing.Crew {

    struct Idle: ~Copyable, Sendable {
        var asleep = 0
        var permits = 0
        var keeper: Clock.Continuous.Instant?
        var roused = false
        var schedules: Thread.Executor.Timed.Schedules
    }
}

extension Thread.Executor.Stealing.Crew.Idle {

    mutating func permit() -> Call? {
        guard permits < asleep else { return nil }
        permits += 1
        return .sleeper
    }

    mutating func rouse() -> Call? {
        guard keeper != nil, !roused else { return nil }
        roused = true
        return .keeper
    }

    mutating func leave() {
        asleep -= 1
        permits = min(permits, asleep)
    }
}
