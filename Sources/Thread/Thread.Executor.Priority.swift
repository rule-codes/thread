extension Thread.Executor {

    @frozen public enum Priority: Sendable, Equatable {
        case tracked
        case ignored
    }
}
