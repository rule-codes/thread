extension Thread.Semaphore {
    @usableFromInline
    enum Condition: Int, Sendable {
        case available = 0
        case shutdown = 1
    }
}

extension Thread.Semaphore.Condition {
    var ordinal: Ordinal {
        Ordinal(UInt(rawValue))
    }
}
