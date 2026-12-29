extension Thread.Timeout {

    static let longest = Swift.Duration.seconds(1 << 33 as Int64)

    static func reachable(_ limit: Swift.Duration) -> Swift.Duration {
        min(max(limit, .zero), longest)
    }
}
