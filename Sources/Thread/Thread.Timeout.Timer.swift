#if canImport(Dispatch)
    import Dispatch
    import Synchronization

    extension Thread.Timeout {
        public final class Timer: Sendable {
            let phase: Phase

            public init(after limit: Swift.Duration, _ fire: @escaping @Sendable () -> Void) {
                let phase = Phase()
                self.phase = phase
                Self.queue.asyncAfter(wallDeadline: .now() + .nanoseconds(Self.nanoseconds(limit))) {
                    if phase.claim(Phase.fired) { fire() }
                }
            }
        }
    }

    extension Thread.Timeout.Timer {
        static let queue = DispatchQueue(label: "Thread.Timeout.Timer")

        static func nanoseconds(_ limit: Swift.Duration) -> Int {
            let (seconds, attoseconds) = limit.components
            guard seconds >= 0, attoseconds >= 0 else { return 0 }
            let (whole, wide) = Int(clamping: seconds).multipliedReportingOverflow(by: 1_000_000_000)
            let (sum, long) = whole.addingReportingOverflow(Int(attoseconds / 1_000_000_000))
            return wide || long ? .max : sum
        }

        @discardableResult
        public func cancel() -> Bool {
            phase.claim(Phase.cancelled)
        }

        public var fired: Bool { phase.value.load(ordering: .acquiring) == Phase.fired }
    }
#endif
