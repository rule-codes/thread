extension Thread.Semaphore {

    @frozen public enum Error: Swift.Error, Sendable, Equatable {

        case shutdown

        case cancelled

        case timeout
    }
}
