import Kernel_Test_Support
import Kernel_Thread
import Standard_Library_Extensions_Test_Support
import Synchronization
import Testing

@testable import Thread

extension Thread.Executor {
    enum Test {
        @Suite struct Unit {}
        @Suite struct `Edge Case` {}
        @Suite struct Integration {}
        @Suite(.serialized) struct Performance {}
    }
}

extension Thread.Executor.Test.Unit {
    @Test
    func `executor conforms to SerialExecutor`() {
        let executor = Thread.Executor()
        let unowned = unsafe executor.asUnownedSerialExecutor()

        _ = unsafe unowned
        executor.shutdown()
    }

    @Test(.timeLimit(.minutes(1)))
    func `executor conforms to TaskExecutor`() async {
        let executor = Thread.Executor()

        await Task(executorPreference: executor) {

        }.value

        executor.shutdown()
    }

    @Test
    func `shutdown completes gracefully`() {
        let executor = Thread.Executor()
        executor.shutdown()

    }

    @Test
    func `second shutdown does nothing`() {
        let executor = Thread.Executor()
        executor.shutdown()
        executor.shutdown()
        #expect(executor.runtime == .terminated)
    }
}

extension Thread.Executor.Test.Unit {
    @Test(.timeLimit(.minutes(2)))
    func `each job runs once under many producers`() async {
        let executor = Thread.Executor()
        let producers = 8
        let perProducer = 500
        // SAFETY: a Mutex, not an actor: it guards only short appends and reads of this record, none across an await; no atomic holds a collection.
        let runs = Mutex([Int](repeating: 0, count: producers * perProducer))
        await withTaskGroup(of: Void.self) { group in
            for producer in 0..<producers {
                group.addTask {
                    var tasks: [Task<Void, Never>] = []
                    for index in 0..<perProducer {
                        let slot = producer * perProducer + index
                        tasks.append(
                            Task(executorPreference: executor) {
                                runs.withLock { $0[slot] += 1 }
                            }
                        )
                    }
                    for task in tasks { await task.value }
                }
            }
        }
        let counts = runs.withLock { $0 }
        #expect(counts.allSatisfy { $0 == 1 })
        executor.shutdown()
    }
}

extension Thread.Executor.Test.`Edge Case` {

    @Test(.timeLimit(.minutes(1)))
    func `enqueue during shutdown drain never overlaps a still-draining job`() async throws {
        struct State {
            var job1Running = false
            var releaseJob1 = false
        }
        let harness = Kernel.Thread.Test.Harness(State())
        let executor = Thread.Executor()
        let activeJobs = Kernel.Thread.Test.Box<Int>(0)
        let concurrentExecutionDetected = Kernel.Thread.Test.Box<Bool>(false)

        Task(executorPreference: executor) {
            activeJobs.withLock { $0 += 1 }
            harness.update { $0.job1Running = true }
            do { try harness.wait(until: { $0.releaseJob1 }, timeout: .seconds(10)) } catch {}
            activeJobs.withLock { $0 -= 1 }
        }

        try harness.wait(until: { $0.job1Running }, timeout: .seconds(10))

        let shutdownThread = try Kernel.Thread.spawn {
            executor.shutdown()
        }

        try await Task.sleep(for: .milliseconds(100))

        Task(executorPreference: executor) {
            let depth = activeJobs.withLock {
                $0 += 1
                return $0
            }
            if depth > 1 {
                concurrentExecutionDetected.withLock { $0 = true }
            }
            activeJobs.withLock { $0 -= 1 }
        }

        let overlapObserved = concurrentExecutionDetected.withLock { $0 }

        harness.update { $0.releaseJob1 = true }

        do throws(Kernel.Thread.Error) {
            try shutdownThread.join()
        } catch {
        }

        #expect(overlapObserved == false)
    }
}

extension Thread.Executor.Test.Integration {
    #if !os(Windows)
        @Test(.timeLimit(.minutes(1)))
        func `a dropped executor does not fault while its thread exits`() async {
            await #expect(processExitsWith: .success) {
                await withTaskGroup(of: Void.self) { group in
                    for _ in 0..<64 {
                        group.addTask {
                            for _ in 0..<1000 {
                                _ = Thread.Executor(thread: .init(stack: .init(size: 67_108_864)))
                            }
                        }
                    }
                }
            }
        }
    #endif

    @Test(.timeLimit(.minutes(1)))
    func `task executor preference executes on thread`() async {
        let executor = Thread.Executor()

        let result = await Task(executorPreference: executor) {
            return 42
        }.value

        #expect(result == 42)
        executor.shutdown()
    }

    @Test(.timeLimit(.minutes(1)))
    func `multiple tasks execute sequentially on same executor`() async {
        let executor = Thread.Executor()

        let r1 = await Task(executorPreference: executor) { 1 }.value
        let r2 = await Task(executorPreference: executor) { 2 }.value
        let r3 = await Task(executorPreference: executor) { 3 }.value

        #expect(r1 == 1)
        #expect(r2 == 2)
        #expect(r3 == 3)
        executor.shutdown()
    }
}

#if !os(Windows)
    #if canImport(Darwin)
        import Darwin
    #elseif canImport(Glibc)
        import Glibc
    #elseif canImport(Musl)
        import Musl
    #endif
    import Synchronization

    extension Thread.Executor.Test {
        final class Ended: Sendable {
            // SAFETY: a thread's end and the test's poll run on different threads; the count is the only state they share.
            private let pending = Mutex<Int>(0)

            func signal() {
                pending.withLock { $0 += 1 }
            }

            func wait(within seconds: Double) -> Bool {
                let deadline = ContinuousClock.now + .seconds(seconds)
                while ContinuousClock.now < deadline {
                    let taken = pending.withLock { count -> Bool in
                        guard count > 0 else { return false }
                        count -= 1
                        return true
                    }
                    if taken { return true }
                    usleep(1_000)
                }
                return false
            }
        }

        final class Ending: Sendable {
            let ended: Thread.Executor.Test.Ended

            init(_ ended: Thread.Executor.Test.Ended) {
                self.ended = ended
            }

            deinit {
                ended.signal()
            }
        }
    }

    extension Thread.Executor.Test.Ending {
        static let key: pthread_key_t = {
            var key = pthread_key_t()
            #if canImport(Darwin)
                _ = unsafe pthread_key_create(&key) { token in
                    unsafe Unmanaged<Thread.Executor.Test.Ending>.fromOpaque(token).release()
                }
            #else
                _ = unsafe pthread_key_create(&key) { token in
                    guard let token = unsafe token else { return }
                    unsafe Unmanaged<Thread.Executor.Test.Ending>.fromOpaque(token).release()
                }
            #endif
            return key
        }()

        static func plant(_ ended: Thread.Executor.Test.Ended) -> Bool {
            guard unsafe pthread_getspecific(key) == nil else { return false }
            _ = unsafe pthread_setspecific(key, Unmanaged.passRetained(Self(ended)).toOpaque())
            return true
        }

        static func plant(on executor: any TaskExecutor, _ ended: Thread.Executor.Test.Ended) async -> Bool {
            await Task(executorPreference: executor) { plant(ended) }.value
        }

        static func count(_ ended: Thread.Executor.Test.Ended, _ count: Int, within seconds: Double) -> Int {
            let deadline = ContinuousClock.now + .seconds(seconds)
            var seen = 0
            while seen < count {
                let left = deadline - ContinuousClock.now
                guard left > .zero else { break }
                let seconds = Double(left.components.seconds) + Double(left.components.attoseconds) / 1e18
                guard ended.wait(within: seconds) else { break }
                seen += 1
            }
            return seen
        }
    }

    extension Thread.Executor.Test.Integration {
        @Test(.timeLimit(.minutes(1)))
        func `each executor's thread lives while it is held and ends when its last reference goes, without shutdown`() async {
            let ended = Thread.Executor.Test.Ended()
            var held = (0..<50).map { _ in Thread.Executor() }
            for executor in held {
                #expect(await Thread.Executor.Test.Ending.plant(on: executor, ended))
            }
            #expect(Thread.Executor.Test.Ending.count(ended, 1, within: 0) == 0)
            held.removeAll()
            #expect(Thread.Executor.Test.Ending.count(ended, 50, within: 10) == 50)
        }
    }
#endif

private actor Owner {
    nonisolated let executor = Thread.Executor()
    nonisolated var unownedExecutor: UnownedSerialExecutor { unsafe executor.asUnownedSerialExecutor() }
    func touch() {}
}

extension Thread.Executor.Test.`Edge Case` {
    @Test(.timeLimit(.minutes(1)))
    func `an executor that its own job frees outlives the enqueue that sent the job`() async {
        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<8 {
                group.addTask {
                    for _ in 0..<2_000 {
                        let owner = Owner()
                        await Task.detached { await owner.touch() }.value
                    }
                }
            }
        }
    }
}

private actor Counted {
    nonisolated let executor = Thread.Executor()
    nonisolated var unownedExecutor: UnownedSerialExecutor { unsafe executor.asUnownedSerialExecutor() }
    var value = 0
    func bump() { value += 1 }
    func run(_ body: @Sendable (isolated Counted) -> Void) { body(self) }
}

extension Thread.Executor.Test.Integration {
    @Test(.timeLimit(.minutes(1)))
    func `each call to an actor on the executor is one hop`() async {
        let counted = Counted()
        let earlier = counted.executor.hops.capture()
        for _ in 0..<1_000 { await counted.bump() }
        let hops = counted.executor.hops.since(earlier)
        #expect(hops > 1)
        #expect(hops <= 1_000)
    }

    @Test(.timeLimit(.minutes(1)))
    func `a lent body on the executor is one hop`() async {
        let counted = Counted()
        let earlier = counted.executor.hops.capture()
        await counted.run { counted in
            for _ in 0..<1_000 { counted.bump() }
        }
        #expect(counted.executor.hops.since(earlier) <= 1)
    }
}

extension Thread.Executor.Test.Unit {

    @Test(.timeLimit(.minutes(1)))
    func `high jobs run before an earlier low job, which runs within the fairness bound`() async {
        let executor = Thread.Executor()
        let order = Thread.Executor.Test.Order()
        let hold = await order.hold(executor)
        let tasks = await order.enqueue(high: 40, on: executor)
        order.release()
        await Thread.Executor.Test.Order.until { order.ran.count == 41 }
        #expect(order.isFair)
        await hold.value
        for task in tasks { await task.value }
        executor.shutdown()
    }
}

extension Thread.Executor.Test.Unit {

    @Test(.hang)
    func `checkIsolated off the executor's thread traps`() async {
        await Thread.Executor.Test.Turn.exit.take()
        defer { Thread.Executor.Test.Turn.exit.give() }

        let result = await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            Thread.Executor().checkIsolated()
        }
        if _isDebugAssertConfiguration() {
            let message = result.map { Swift.String(decoding: $0.standardErrorContent, as: UTF8.self) } ?? ""
            #expect(message.contains("Thread.Executor: expected current thread"))
        }
    }

    @Test(.timeLimit(.minutes(1)))
    func `an executor that runs its jobs as a task executor keeps a task on its thread across a suspension`() async {
        let executor = Thread.Executor(mode: .task)
        let isolated = await Task(executorPreference: executor) { () -> [Bool?] in
            let before = executor.isIsolatingCurrentContext()
            await Task.yield()
            return [before, executor.isIsolatingCurrentContext()]
        }.value
        #expect(isolated == [true, true])
        executor.shutdown()
    }

    @Test(.timeLimit(.minutes(1)))
    func `isolation holds on the executor's thread only, and is unknown after shutdown`() async {
        let executor = Thread.Executor()
        #expect(executor.isIsolatingCurrentContext() == false)
        let inside = await Task(executorPreference: executor) { () -> Bool? in
            executor.checkIsolated()
            return executor.isIsolatingCurrentContext()
        }.value
        #expect(inside == true)
        executor.shutdown()
        #expect(executor.isIsolatingCurrentContext() == nil)
    }
}

extension Thread.Executor.Test.Unit {

    @Test(.timeLimit(.minutes(1)))
    func `a job reads the name its executor was given`() async {
        let executor = Thread.Executor(thread: .init(name: "ledger"))
        let name = await Task(executorPreference: executor) { Kernel.Thread.Test.name() }.value
        #expect(name == "ledger")
        executor.shutdown()
    }

    @Test(.timeLimit(.minutes(1)))
    func `an executor made without options names its thread executor`() async {
        let executor = Thread.Executor()
        let name = await Task(executorPreference: executor) { Kernel.Thread.Test.name() }.value
        #expect(name == "executor")
        executor.shutdown()
    }

    @Test(.timeLimit(.minutes(1)))
    func `options with only a stack keep the name of the executor`() async {
        let executor = Thread.Executor(thread: .init(stack: .init(size: 1_048_576)))
        let name = await Task(executorPreference: executor) { Kernel.Thread.Test.name() }.value
        #expect(name == "executor")
        executor.shutdown()
    }

    @Test(.timeLimit(.minutes(1)))
    func `a name that is too long is cut at a character`() async {
        let executor = Thread.Executor(thread: .init(name: "ledger-entries" + Swift.String(repeating: "é", count: 40)))
        let name = await Task(executorPreference: executor) { Kernel.Thread.Test.name() }.value
        #if os(Linux)
            #expect(name == "ledger-entries")
        #elseif os(macOS) || os(iOS) || os(tvOS) || os(watchOS) || os(visionOS)
            #expect(name == "ledger-entries" + Swift.String(repeating: "é", count: 24))
        #endif
        executor.shutdown()
    }

    @Test(.timeLimit(.minutes(1)))
    func `a job recurses deeper than the default stack on a larger one`() async {
        let executor = Thread.Executor(thread: .init(stack: .init(size: 67_108_864)))
        let depth = await Task(executorPreference: executor) { Thread.Executor.Test.Descent.descend(32 << 20) }.value
        #expect(depth > 0)
        executor.shutdown()
    }
}
