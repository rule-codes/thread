#if os(Windows)

    extension Thread.Executor.System.Core {

        // SAFETY: executor is an unowned reference to the executor that owns this state, which waits for its jobs before it goes.
        @safe struct State: ~Copyable {
            var outstanding: Int
            var draining: Bool
            var closed: Bool
            var schedules: Thread.Executor.Timed.Schedules
            var executor: UnownedTaskExecutor?

            init(count: Thread.Executor.Timed.Count) {
                self.outstanding = 0
                self.draining = false
                self.closed = false
                self.schedules = .init(count: count)
                unsafe self.executor = nil
            }
        }
    }

    extension Thread.Executor.System.Core.State {

        mutating func close() -> Bool {
            guard draining, outstanding == 0, schedules.isEmpty else { return false }
            closed = true
            return true
        }
    }

#endif
