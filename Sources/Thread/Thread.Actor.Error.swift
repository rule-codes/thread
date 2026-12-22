extension Thread.Actor {

    @frozen public enum Error: Swift.Error, Equatable {

        case shutdown
    }
}
