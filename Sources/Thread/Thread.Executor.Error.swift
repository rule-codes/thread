extension Thread.Executor {

    @frozen public enum Error: Swift.Error, Equatable {

        case running
    }
}
