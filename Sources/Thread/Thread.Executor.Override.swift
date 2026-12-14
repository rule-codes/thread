extension Thread.Executor {

    @frozen public enum Override: Sendable, Equatable {
        case tracked
        case ignored
    }
}
