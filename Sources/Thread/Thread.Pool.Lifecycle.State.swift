extension Thread.Pool.Lifecycle {

    struct State: Sendable {
        var open = true
        var count = 0
        var free: Int
        var deliveries: [ObjectIdentifier: Delivery] = [:]
        var waiting: [ObjectIdentifier] = []
        var timer: Timer?
        var generation: UInt64 = 0
    }
}
