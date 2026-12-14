#if (os(macOS) || os(Linux)) && !DEBUG
    import Benchmark
    import Executor
    import Synchronization
    import Testing
    import Thread

    private final class Parked: Swift.Sendable {
        let started = Atomic<Swift.Bool>(false)
        let released = Atomic<Swift.Bool>(false)
        let wait = Thread.Executor.Wait.Condvar()
    }

    extension Allocations {
        // SAFETY: the counted suite is serialized; the job is allocated once, zeroed, and never freed or run.
        nonisolated(unsafe) static let queued: UnownedJob = {
            let job = UnsafeMutableRawPointer.allocate(byteCount: 64, alignment: 16)
            unsafe job.initializeMemory(as: Swift.UInt.self, repeating: 0, count: 8)
            return Executor.Job.Link(word: Swift.UInt(bitPattern: job)).job
        }()

        static let occupied: Thread.Executor = {
            let executor = Thread.Executor()
            let parked = Parked()
            Task(executorPreference: executor) {
                parked.started.store(true, ordering: .releasing)
                parked.wait.withLock {
                    while !parked.released.load(ordering: .acquiring) {
                        parked.wait.wait()
                    }
                }
            }
            while !parked.started.load(ordering: .acquiring) {}
            return executor
        }()

        static let idle = Thread.Executor.Cooperative()

        @Test
        func `Executor.enqueue pushes the job into its inbox without an allocation`() {
            let executor = Self.occupied
            Self.record("Thread.Executor.enqueue(_:)", expected: 0) {
                executor.enqueue(Self.queued)
            }
        }

        @Test
        func `Cooperative.enqueue pushes the job into its inbox without an allocation`() {
            Self.record("Thread.Executor.Cooperative.enqueue(_:)", expected: 0) {
                Self.idle.enqueue(Self.queued)
            }
        }

        #if os(Linux)
            @Test
            func `Main.enqueue pushes the job into its inbox without an allocation`() {
                Self.record("Thread.Executor.Main.enqueue(_:)", expected: 0) {
                    Thread.Executor.Main.shared.enqueue(ExecutorJob(Self.queued))
                }
            }
        #endif
    }
#endif
