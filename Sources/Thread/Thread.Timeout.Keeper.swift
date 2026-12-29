import Clock_Concurrency

extension Thread.Timeout {
    actor Keeper {
        nonisolated let executor: Thread.Executor

        init() {
            self.executor = Thread.Executor()
        }
    }
}

extension Thread.Timeout.Keeper {
    static let shared = Thread.Timeout.Keeper()
}

extension Thread.Timeout.Keeper {
    nonisolated var unownedExecutor: UnownedSerialExecutor {
        unsafe executor.asUnownedSerialExecutor()
    }

    func sleep<Kept: Clock.`Protocol`<Swift.Duration>>(on clock: Kept, for limit: Swift.Duration, then fire: @Sendable () -> Void) async {
        do {
            try await clock.sleep(until: clock.now.advanced(by: Thread.Timeout.reachable(limit)), tolerance: nil)
        } catch {
            return
        }
        fire()
    }
}
