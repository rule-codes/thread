extension Thread.Pool {

    @frozen public enum Error: Swift.Error, Sendable, Equatable {

        case capacity

        case cancelled

        case timeout

        case shutdown
    }
}
