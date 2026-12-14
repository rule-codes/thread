extension Thread.Pool.Lifecycle {

    struct State: Sendable {
        var open = true
        var count = 0
        var deliveries: [ObjectIdentifier: CheckedContinuation<Thread.Pool.Error?, Never>] = [:]
    }
}
