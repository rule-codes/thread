extension Thread.Executor.Stealing.Crew {

    struct Idle: Sendable {
        var asleep = 0
        var permits = 0
    }
}
