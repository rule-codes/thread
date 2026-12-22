extension Thread.Pool {
    protocol Work: AnyObject, Sendable {
        func start(on pool: Thread.Pool)
    }
}
