#if canImport(Dispatch)
    public import Clock_Concurrency

    extension Executor {
        /// Waits with a time limit on the wall clock.
        ///
        /// A limit here is measured on the wall clock and kept by a timer on a dispatch queue of its own, so it ends
        /// a wait however busy Swift's cooperative pool is, and in a process whose uptime does not move, where a
        /// sleep on `ContinuousClock` or `SuspendingClock` would never end.
        public enum Timeout {}
    }

    extension Executor.Timeout {
        /// What `operation` gives, or nil at the first of: `limit` passing on the wall clock, or the cancellation of
        /// the waiting task.
        ///
        /// The operation runs as a task of its own, isolated as it is declared. It is not stopped when the wait ends
        /// without it: what it gives later is dropped. `expired` is called once when the limit ends the wait, never
        /// when the answer or a cancellation does. A limit of no time or less ends the wait at once: `expired` is
        /// called and the operation never starts. The answer is handed over once, so it need not be `Sendable`.
        public static func answer<Answer>(
            within limit: Swift.Duration,
            expired: (@Sendable () -> Void)? = nil,
            _ operation: @escaping @Sendable @isolated(any) () async -> sending Answer
        ) async -> sending Answer? {
            await wait(within: limit, expired: expired) { ending in
                Task { _ = ending.end(with: await operation()) }
            }
        }

        /// `answer(within:expired:_:)` with the operation's task preferring `executor`, so a call that blocks its
        /// thread blocks one of that executor's.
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

        /// `answer(within:on:expired:_:)` with the limit kept on `clock` instead of the wall clock: it passes when
        /// `clock` reaches it, and with a clock a test moves, only then.
        ///
        /// The limit sleeps on `Keeper`, an actor on a thread of its own, so it ends the wait however busy the
        /// cooperative pool is, and a clock that resumes a sleeper on its actor, as `Clock.Test` does, can wake it.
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

        /// The wait the `answer` forms share: `arm` starts the limit, which calls the function it is given when it
        /// passes and gives the function that disarms it; `start` begins the operation's task, which ends `ending`
        /// with its answer. Without `arm`, the limit is a `Timer` on the wall clock.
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

        /// Waits `limit` of wall time, or until the waiting task is cancelled. A limit of no time or less returns
        /// without suspending.
        public static func pause(_ limit: Swift.Duration) async {
            guard limit > .zero else { return }
            let ending = Ending<Never>()
            let timer = Timer(after: limit) { _ = ending.end(with: nil) }
            defer { timer.cancel() }
            _ = await withTaskCancellationHandler {
                await withCheckedContinuation { ending.begin($0) }
            } onCancel: {
                _ = ending.end(with: nil)
            }
        }
    }
#endif
