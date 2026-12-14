extension Thread.Actor {

    @frozen public enum Error: Swift.Error, Sendable, Equatable {

        case shutdown
    }
}
