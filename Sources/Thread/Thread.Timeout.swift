public import Clock_Concurrency

extension Thread {
    @frozen public enum Timeout {}
}

extension Thread.Timeout {
    public static func answer<Answer>(
        within limit: Swift.Duration,
        expired: (@Sendable () -> Void)? = nil,
        _ operation: @escaping @Sendable @isolated(any) () async -> sending Answer
    ) async -> sending Answer? {
        await wait(within: limit, expired: expired) { ending in
            Task { _ = ending.end(with: await operation()) }
        }
    }

    public static func answer<Answer>(
        within limit: Swift.Duration,
        on executor: some TaskExecutor,
        expired: (@Sendable () -> Void)? = nil,
        _ operation: @escaping @Sendable @isolated(any) () async -> sending Answer
    ) async -> sending Answer? {
        await wait(within: limit, expired: expired) { ending in
            Task(executorPreference: executor) { _ = ending.end(with: await operation()) }
        }
    }

    public static func answer<Answer>(
        within limit: Swift.Duration,
        measured measure: Measure,
        expired: (@Sendable () -> Void)? = nil,
        _ operation: @escaping @Sendable @isolated(any) () async -> sending Answer
    ) async -> sending Answer? {
        await wait(within: limit, expired: expired, arm: measure.arm(limit)) { ending in
            Task { _ = ending.end(with: await operation()) }
        }
    }

    public static func answer<Answer, Kept: Clock.Nonsending<Swift.Duration>>(
        within limit: Swift.Duration,
        clock: Kept,
        on executor: some TaskExecutor,
        expired: (@Sendable () -> Void)? = nil,
        _ operation: @escaping @Sendable @isolated(any) () async -> sending Answer
    ) async -> sending Answer? {
        await wait(
            within: limit,
            expired: expired,
            arm: { fire in
                let sleeping = Task(executorPreference: Keeper.shared.executor) {
                    await Keeper.shared.sleep(on: clock, for: limit, then: fire)
                }
                return { sleeping.cancel() }
            },
            start: { ending in Task(executorPreference: executor) { _ = ending.end(with: await operation()) } }
        )
    }

    static func wait<Answer>(
        within limit: Swift.Duration,
        expired: (@Sendable () -> Void)?,
        arm: ((@escaping @Sendable () -> Void) -> @Sendable () -> Void)? = nil,
        start: (Ending<Answer>) -> Void
    ) async -> sending Answer? {
        guard limit > .zero else {
            expired?()
            return nil
        }
        let ending = Ending<Answer>()
        let fire: @Sendable () -> Void = {
            if ending.end(with: nil) { expired?() }
        }
        let disarm: @Sendable () -> Void
        if let arm {
            disarm = arm(fire)
        } else {
            let timer = Timer(after: limit, fire)
            disarm = { timer.cancel() }
        }
        defer { disarm() }
        start(ending)
        return await withTaskCancellationHandler {
            await withCheckedContinuation { ending.begin($0) }
        } onCancel: {
            _ = ending.end(with: nil)
        }
    }

    public static func pause(_ limit: Swift.Duration, measured measure: Measure = .continuous) async {
        guard limit > .zero else { return }
        let ending = Ending<Never>()
        let fire: @Sendable () -> Void = { _ = ending.end(with: nil) }
        let disarm: @Sendable () -> Void
        if let arm = measure.arm(limit) {
            disarm = arm(fire)
        } else {
            let timer = Timer(after: limit, fire)
            disarm = { timer.cancel() }
        }
        defer { disarm() }
        _ = await withTaskCancellationHandler {
            await withCheckedContinuation { ending.begin($0) }
        } onCancel: {
            _ = ending.end(with: nil)
        }
    }
}
