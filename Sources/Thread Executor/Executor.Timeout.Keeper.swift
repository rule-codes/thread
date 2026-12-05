#if canImport(Dispatch)
    import Clock_Concurrency

    extension Executor.Timeout {
        /// The actor every limit kept on a clock sleeps on. It runs on a thread of its own, so a limit wakes
        /// however busy the cooperative pool is, and it is an actor, so a clock that resumes a sleeper on its actor
        /// can wake it there.
        actor Keeper {
            nonisolated let executor: Kernel.Thread.Executor

            init() {
                self.executor = Kernel.Thread.Executor()
            }
        }
    }

    extension Executor.Timeout.Keeper {
        static let shared = Executor.Timeout.Keeper()
    }

    extension Executor.Timeout.Keeper {
        nonisolated var unownedExecutor: UnownedSerialExecutor {
            unsafe executor.asUnownedSerialExecutor()
        }

        /// Sleeps until `clock` has moved `limit` on from now, then calls `fire`; a cancelled sleep calls nothing.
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
