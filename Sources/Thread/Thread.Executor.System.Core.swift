#if os(Windows)
    import Executor
    import Kernel_Thread
    import Synchronization

    extension Thread.Executor.System {

        final class Core: Sendable {
            private let pool: Kernel.Thread.Pool
            private let environment: Kernel.Thread.Pool.Environment
            // SAFETY: enqueues and pool callbacks are synchronous and arrive on any thread, so no actor can own the counts and the schedules; a lock, not atomics, because they change together.
            private let state: Mutex<State>
            private let drained: Thread.Gate
            let tally: Thread.Executor.Timed.Count

            init(
                pool: consuming Kernel.Thread.Pool,
                environment: Kernel.Thread.Pool.Environment
            ) {
                let tally = Thread.Executor.Timed.Count()
                self.pool = pool
                self.environment = environment
                self.state = Mutex(State(count: tally))
                self.drained = Thread.Gate()
                self.tally = tally
            }
        }
    }

    extension Thread.Executor.System.Core {

        // SAFETY: the executor outlives every job that runs on it: a task retains its executor, and deinit waits for the accepted jobs.
        func adopt(_ executor: UnownedTaskExecutor) {
            state.withLock { unsafe $0.executor = executor }
        }

        func timer() -> Kernel.Thread.Pool.Timer {
            do throws(Kernel.Thread.Pool.Error) {
                return try Kernel.Thread.Pool.Timer(on: pool, in: environment) { [self] firing in
                    fire { delay in firing.schedule(after: delay) }
                }
            } catch {
                preconditionFailure("Thread.Executor.System: no timer on the pool: \(error)")
            }
        }

        var isCurrent: Bool {
            Thread.Executor.Current.slot.value === self
        }

        var runtime: Executor::Executor.Runtime {
            state.withLock { state in
                if state.closed { return .terminated }
                return state.draining ? .draining : .running
            }
        }
    }

    extension Thread.Executor.System.Core {

        func enqueue(_ job: UnownedJob) {
            let accepted = state.withLock { state in
                guard !state.closed else { return false }
                state.outstanding += 1
                return true
            }
            guard accepted else {
                preconditionFailure("Thread.Executor.System.enqueue(_:) after shutdown() drained it: the job cannot run on the executor")
            }
            submit(job)
        }

        func schedule(
            _ job: UnownedJob,
            at instant: Thread.Executor.Timed.Instant,
            tolerance: Swift.Duration,
            arm: (Swift.Duration) -> Void
        ) {
            let kept = state.withLock { state in
                guard !state.draining else { return false }
                state.schedules.schedule(job, at: instant, tolerance: tolerance)
                if let delay = state.schedules.wake.remaining(at: Clock.Continuous.now) { arm(delay) }
                return true
            }
            if !kept { enqueue(job) }
        }

        private func fire(arm: (Swift.Duration) -> Void) {
            let due = state.withLock { state in
                var due: [UnownedJob] = []
                state.schedules.fire { due.append($0) }
                state.outstanding += due.count
                if let delay = state.schedules.wake.remaining(at: Clock.Continuous.now) { arm(delay) }
                return due
            }
            for job in due { submit(job) }
        }

        private func submit(_ job: UnownedJob) {
            do throws(Kernel.Thread.Pool.Error) {
                try pool.submit(in: environment) { [self] _ in run(job) }
            } catch {
                preconditionFailure("Thread.Executor.System: the pool took no job: \(error)")
            }
        }

        private func run(_ job: UnownedJob) {
            guard let executor = unsafe state.withLock({ unsafe $0.executor }) else {
                preconditionFailure("Thread.Executor.System: a job reached a pool that no executor runs")
            }
            let previous = Thread.Executor.Current.slot.value
            Thread.Executor.Current.slot.value = self
            unsafe Thread.Executor.runJob(job, onTask: executor, followsOverride: false)
            Thread.Executor.Current.slot.value = previous

            let last = state.withLock { state in
                state.outstanding -= 1
                return state.close()
            }
            if last { drained.open() }
        }

        func shutdown() {
            let (due, last) = state.withLock { state in
                state.draining = true
                var due: [UnownedJob] = []
                state.schedules.flush { due.append($0) }
                state.outstanding += due.count
                return (due, state.close())
            }
            for job in due { submit(job) }
            if last { drained.open() }
            guard !isCurrent else { return }
            drained.wait()
        }
    }

#endif
