#if (os(macOS) || os(Linux)) && !DEBUG
    import Testing
    import Thread

    extension Allocations {
        static let far = ContinuousClock.now.advanced(by: .seconds(1_000_000))

        @Test
        func `Cooperative.enqueue after a delay allocates the link that holds the job`() {
            Self.record("Thread.Executor.Cooperative.enqueue(_:after:tolerance:clock:)", expected: 1) {
                Self.idle.enqueue(ExecutorJob(Self.queued), after: .seconds(1_000_000), clock: ContinuousClock())
            }
        }

        @Test
        func `Cooperative.enqueue at an instant allocates the link that holds the job`() {
            Self.record("Thread.Executor.Cooperative.enqueue(_:at:tolerance:clock:)", expected: 1) {
                Self.idle.enqueue(ExecutorJob(Self.queued), at: Self.far, clock: ContinuousClock())
            }
        }
    }
#endif
