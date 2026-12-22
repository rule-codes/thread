extension Thread.Executor {

    @frozen public enum Override: Equatable {
        case tracked
        case ignored
    }
}
