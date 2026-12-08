import Kernel_Test_Support
import Synchronization
import Testing
@testable import Thread

extension Thread.Executor.Stealing {
    enum Test {
        @Suite struct Unit {}
    }
}

private final class OneShot: Sendable {
    private let resumed = Atomic<Bool>(false)

    func claim() -> Bool {
        !resumed.exchange(true, ordering: .sequentiallyConsistent)
    }
}

private final class Backlog: Sendable {
    let started = Atomic<Bool>(false)
    let released = Atomic<Bool>(false)
    let completed = Atomic<Int>(0)
}

private func withDeadline<T: Sendable>(
    _ deadline: Swift.Duration = .seconds(15),
    _ operation: @escaping @Sendable () async -> T
) async -> T? {
    let gate = OneShot()
    return await withCheckedContinuation { (continuation: CheckedContinuation<T?, Never>) in
        Task {
            let value = await operation()
            if gate.claim() { continuation.resume(returning: value) }
        }
        Task {
            do { try await Task.sleep(for: deadline) } catch {}
            if gate.claim() { continuation.resume(returning: nil) }
        }
    }
}

extension Thread.Executor.Stealing.Test.Unit {
    @Test
    func `stealing pool creates and shuts down`() {
        let pool = Thread.Executor.Stealing(.init(count: 2))
        pool.shutdown()
    }

    @Test(.timeLimit(.minutes(2)))
    func `enqueue after every worker has exited runs the job instead of hanging`() async throws {
        let pool = Thread.Executor.Stealing(.init(count: 2))
        pool.shutdown()

        let result = await withDeadline {
            await Task(executorPreference: pool) { 42 }.value
        }
        #expect(result == 42)
    }

    @Test(.timeLimit(.minutes(2)))
    func `more jobs than a worker deque holds all run`() async {
        let pool = Thread.Executor.Stealing(.init(count: 1))
        let backlog = Backlog()
        let blocker = Task(executorPreference: pool) {
            backlog.started.store(true, ordering: .releasing)
            while !backlog.released.load(ordering: .acquiring) {}
        }
        // The blocker runs on the pool's own thread, so this spin ends without a suspension.
        while !backlog.started.load(ordering: .acquiring) {}

        let tasks = (0..<2048).map { _ in
            Task(executorPreference: pool) {
                _ = backlog.completed.add(1, ordering: .relaxed)
            }
        }
        backlog.released.store(true, ordering: .releasing)

        let completed = await withDeadline {
            await blocker.value
            for task in tasks {
                await task.value
            }
            return backlog.completed.load(ordering: .relaxed)
        }
        #expect(completed == 2048)
        pool.shutdown()
    }

    @Test
    func `second shutdown does nothing`() {
        let pool = Thread.Executor.Stealing(.init(count: 2))
        pool.shutdown()
        pool.shutdown()
    }

    @Test
    func `priority defaults to ignored`() {
        let options = Thread.Executor.Stealing.Options(count: 2)
        #expect(options.priority == .ignored)
    }

    @Test
    func `tracked priority runs jobs correctly`() async {
        let pool = Thread.Executor.Stealing(
            .init(count: 2, priority: .tracked)
        )
        let result = await Task(executorPreference: pool) { 42 }.value
        #expect(result == 42)
        pool.shutdown()
    }
}

#if !os(Windows)
    import Dispatch

    extension Thread.Executor.Stealing.Test.Unit {
        /// Leaves a token on each of a pool's `count` threads: `count` tasks that each wait until all have
        /// arrived, so each holds a thread of its own while it plants.
        static func plant(on pool: Thread.Executor.Stealing, count: Int, _ ended: DispatchSemaphore) async -> Int {
            let arrived = DispatchSemaphore(value: 0)
            let gate = DispatchSemaphore(value: 0)
            return await withTaskGroup(of: Bool.self) { group in
                for _ in 0..<count {
                    group.addTask(executorPreference: pool) {
                        let planted = Thread.Executor.Test.Ending.plant(ended)
                        arrived.signal()
                        return planted && gate.wait(timeout: .now() + 10) == .success
                    }
                }
                if Thread.Executor.Test.Ending.count(arrived, count, within: 10) == count {
                    for _ in 0..<count { gate.signal() }
                }
                var planted = 0
                for await done in group where done { planted += 1 }
                return planted
            }
        }

        @Test
        func `each stealing pool's threads live while it is held and end when its last reference goes, without shutdown`() async {
            let ended = DispatchSemaphore(value: 0)
            var held = (0..<10).map { _ in Thread.Executor.Stealing(.init(count: 4)) }
            for pool in held {
                #expect(await Self.plant(on: pool, count: 4, ended) == 4)
            }
            #expect(Thread.Executor.Test.Ending.count(ended, 1, within: 0) == 0)
            held.removeAll()
            #expect(Thread.Executor.Test.Ending.count(ended, 40, within: 10) == 40)
        }
    }
#endif

extension Thread.Executor.Stealing.Test.Unit {
    @Test(.timeLimit(.minutes(2)))
    func `each task the pool is given is one hop`() async {
        let pool = Thread.Executor.Stealing(.init(count: 2))
        let earlier = pool.hops.capture()
        for _ in 0..<100 {
            await Task(executorPreference: pool) {}.value
        }
        #expect(pool.hops.since(earlier) >= 100)
        pool.shutdown()
    }
}
