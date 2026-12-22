extension Thread.Pool {

    @frozen public enum Error: Swift.Error, Equatable {

        case capacity

        case cancelled

        case timeout

        case shutdown
    }
}
