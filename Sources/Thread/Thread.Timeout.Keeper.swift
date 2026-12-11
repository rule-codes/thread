#if canImport(Dispatch)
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

        func sleep<Kept: Clock.Nonsending<Swift.Duration>>(on clock: Kept, for limit: Swift.Duration, then fire: @Sendable () -> Void) async {
            do {
                try await clock.sleep(until: clock.now.advanced(by: limit), tolerance: nil)
            } catch {
                return
            }
            fire()
        }
    }
#endif
