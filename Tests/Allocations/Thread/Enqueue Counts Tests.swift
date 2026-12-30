#if (os(macOS) || os(Linux)) && !DEBUG
    import Benchmark
    import Executor
    import Synchronization
    import Synchronizer
    import Testing
    import Thread

    private final class Parked: Swift.Sendable {
        let started = Atomic<Swift.Bool>(false)
        let released = Atomic<Swift.Bool>(false)
        // SAFETY: this lock is what the test exercises, so no actor or atomic can take its place.
        let wait = Synchronizer.Blocking<1>()
    }

    #if os(Linux)
        private final class Captured: TaskExecutor {
            // SAFETY: enqueue is synchronous and may run on any thread, so no actor can hold the jobs.
            let jobs = Mutex<[UnownedJob]>([])

            func enqueue(_ job: consuming ExecutorJob) {
                let job = UnownedJob(job)
                jobs.withLock { $0.append(job) }
            }
        }
    #endif

    extension Allocations {
        // SAFETY: the counted suite is serialized; the job is allocated once, zeroed, and never freed or run.
        static let queued: UnownedJob = {
            let job = UnsafeMutableRawPointer.allocate(byteCount: 64, alignment: 16)
            unsafe job.initializeMemory(as: Swift.UInt.self, repeating: 0, count: 8)
            guard let word = Executor.Job.Inbox.Word(Swift.UInt(bitPattern: job)) else {
                preconditionFailure("the job is aligned to sixteen bytes")
            }
            return Executor.Job.Link(word: word).job
        }()

        static let occupied: Thread.Executor = {
            let executor = Thread.Executor()
            Self.occupy(executor)
            return executor
        }()

        static func occupy(_ executor: some TaskExecutor) {
            let parked = Parked()
            Task(executorPreference: executor) {
                parked.started.store(true, ordering: .releasing)
                parked.wait.synchronize {
                    while !parked.released.load(ordering: .acquiring) {
                        _ = parked.wait.wait(condition: 0, until: .never)
                    }
                }
            }
            while !parked.started.load(ordering: .acquiring) {}
        }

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

        #if !os(Windows)
            static let polling: Thread.Executor.Polling = {
                let source = Kernel.Event.Source(
                    driver: Kernel.Event.Driver(
                        add: { _, _, _, _ in },
                        modify: { _, _, _, _, _ in },
                        remove: { _, _, _ in },
                        arm: { _, _, _ in },
                        poll: { _, _ in 0 },
                        close: {}
                    ),
                    wakeup: Kernel.Wakeup.Channel(signal: {})
                )
                let executor = Thread.Executor.Polling(source: source) { _ in .continue }
                Self.occupy(executor)
                return executor
            }()

            static let completion: Thread.Executor.Completion = {
                let kernel = Kernel.Completion(
                    driver: Kernel.Completion.Driver(
                        submit: { _, _ in },
                        flush: { .zero },
                        drain: { _ in .zero },
                        wait: { _, _ in .wakeup },
                        close: {}
                    ),
                    wakeup: Kernel.Wakeup.Channel(signal: {}),
                    notification: nil,
                    capabilities: .init()
                )
                let executor = Thread.Executor.Completion(kernel: kernel) { _ in .continue }
                Self.occupy(executor)
                return executor
            }()

            @Test
            func `Polling.enqueue pushes the job into its inbox without an allocation`() {
                let executor = Self.polling
                Self.record("Thread.Executor.Polling.enqueue(_:)", expected: 0) {
                    executor.enqueue(Self.queued)
                }
            }

            @Test
            func `Completion.enqueue pushes the job into its inbox without an allocation`() {
                let executor = Self.completion
                Self.record("Thread.Executor.Completion.enqueue(_:)", expected: 0) {
                    executor.enqueue(Self.queued)
                }
            }
        #endif

        #if os(Linux)
            @Test
            func `Main.enqueue and the shutdown that runs its jobs allocate nothing`() {
                let captured = Captured()
                _ = Task(executorPreference: captured) {}
                _ = Task(executorPreference: captured) {}
                var jobs = captured.jobs.withLock { $0 }
                Self.record("Thread.Executor.Main.enqueue(_:)", expected: 0) {
                    Thread.Executor.Main.shared.enqueue(ExecutorJob(jobs.removeLast()))
                }
                Self.record("Thread.Executor.Main.shutdown()", expected: 0) {
                    Thread.Executor.Main.shared.shutdown()
                }
            }
        #endif
    }
#endif
