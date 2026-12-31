extension Thread.Executor.Timed {

    enum Instant: Sendable {
        case continuous(Clock.Continuous.Instant)
        case suspending(Clock.Suspending.Instant)
    }
}

extension Thread.Executor.Timed.Instant {

    init<Kept: _Concurrency.Clock>(after delay: Kept.Duration, clock: Kept) {
        guard let delay = delay as? Swift.Duration else {
            preconditionFailure("Thread.Executor: a timed job's clock measures in Swift.Duration")
        }
        self =
            if clock is SuspendingClock {
                .suspending(Self.instant(delay, after: Clock.Suspending.now))
            } else {
                .continuous(Self.instant(delay, after: Clock.Continuous.now))
            }
    }

    init<Kept: _Concurrency.Clock>(at instant: Kept.Instant, clock: Kept) {
        let now = clock.now
        self.init(after: now.duration(to: max(instant, now)), clock: clock)
    }

    private static func instant<Domain>(_ delay: Swift.Duration, after now: Clock.Instant<Domain>) -> Clock.Instant<Domain> {
        Clock.Deadline.after(delay, from: now).instant ?? Clock.Instant(offset: Swift.Duration(attoseconds: .max))
    }

    static func tolerance<Span>(_ tolerance: Span?) -> Swift.Duration {
        guard let tolerance = tolerance as? Swift.Duration else { return .zero }
        return max(tolerance, .zero)
    }

    #if os(macOS) || os(iOS) || os(tvOS) || os(watchOS) || os(visionOS)
        var delay: Swift.Duration {
            let remaining =
                switch self {
                case .continuous(let instant):
                    Clock.Deadline.at(instant).remaining(at: Clock.Continuous.now)

                case .suspending(let instant):
                    Clock.Deadline.at(instant).remaining(at: Clock.Suspending.now)
                }
            return Thread.Timeout.reachable(remaining ?? Thread.Timeout.longest)
        }
    #endif
}
