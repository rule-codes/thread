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
                .suspending(Clock.Suspending.Instant(offset: Clock.Suspending.now.offset + delay))
            } else {
                .continuous(Clock.Continuous.Instant(offset: Clock.Continuous.now.offset + delay))
            }
    }

    init<Kept: _Concurrency.Clock>(at instant: Kept.Instant, clock: Kept) {
        self.init(after: clock.now.duration(to: instant), clock: clock)
    }

    static func tolerance<Span>(_ tolerance: Span?) -> Swift.Duration {
        guard let tolerance = tolerance as? Swift.Duration else { return .zero }
        return max(tolerance, .zero)
    }

    #if os(macOS) || os(iOS) || os(tvOS) || os(watchOS) || os(visionOS)
        var delay: Swift.Duration {
            switch self {
            case .continuous(let instant):
                max(instant.offset - Clock.Continuous.now.offset, .zero)

            case .suspending(let instant):
                max(instant.offset - Clock.Suspending.now.offset, .zero)
            }
        }
    #endif
}
