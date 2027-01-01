import Kernel_Test_Support
import Kernel_Thread
import Standard_Library_Extensions_Test_Support
import Testing

@testable import Thread

extension Thread.Executor.Sharded {
    enum Test {
        @Suite struct Unit {}
        @Suite struct `Edge Case` {}
        @Suite struct Integration {}
        @Suite(.serialized) struct Performance {}
    }
}

extension Thread.Executor.Sharded.Test.Unit {
    @Test
    func `init with default options creates threads`() {
        let pool = Thread.Executor.Sharded()
        #expect(pool.count > 0)
        #expect(pool.count <= 4)
        pool.shutdown()
    }

    @Test
    func `init with custom count`() {
        let pool = Thread.Executor.Sharded(.init(count: 2))
        #expect(pool.count == 2)
        pool.shutdown()
    }

    @Test
    func `next returns an executor`() {
        let pool = Thread.Executor.Sharded(.init(count: 2))
        let executor = pool.next()
        _ = unsafe executor.asUnownedSerialExecutor()
        pool.shutdown()
    }

    @Test
    func `executor(at:) returns executor at index`() {
        let pool = Thread.Executor.Sharded(.init(count: 2))
        let e0 = pool.executor(at: 0)
        let e1 = pool.executor(at: 1)
        _ = unsafe e0.asUnownedSerialExecutor()
        _ = unsafe e1.asUnownedSerialExecutor()
        pool.shutdown()
    }

    @Test
    func `executor(at:) wraps around`() {
        let pool = Thread.Executor.Sharded(.init(count: 2))
        let e0 = pool.executor(at: 0)
        let e2 = pool.executor(at: 2)

        _ = unsafe e0.asUnownedSerialExecutor()
        _ = unsafe e2.asUnownedSerialExecutor()
        pool.shutdown()
    }

    @Test(.hang)
    func `a pool asked for no threads has one, which every index names`() async {
        let pool = Thread.Executor.Sharded(.init(count: 0))
        #expect(pool.count == 1)
        #expect(pool.next() === pool.executor(at: 7))
        #expect(await Task(executorPreference: pool.next()) { 42 }.value == 42)
        pool.shutdown()
    }

    @Test
    func `shutdown completes gracefully`() {
        let pool = Thread.Executor.Sharded(.init(count: 2))
        pool.shutdown()

    }

    @Test
    func `second shutdown does nothing`() {
        let pool = Thread.Executor.Sharded(.init(count: 2))
        pool.shutdown()
        pool.shutdown()
        #expect(pool.runtime == .terminated)
    }

    @Test
    func `priority defaults to ignored`() {
        let options = Thread.Executor.Sharded.Options(count: 2)
        #expect(options.override == .ignored)
    }

    @Test(.hang)
    func `tracked priority runs jobs correctly`() async {
        let pool = Thread.Executor.Sharded(
            .init(count: 2, override: .tracked)
        )
        let result = await Task(executorPreference: pool.next()) { 42 }.value
        #expect(result == 42)
        pool.shutdown()
    }
}

extension Thread.Executor.Sharded.Test.Unit {
    @Test
    func `isIsolatingCurrentContext returns false from non-shard thread`() {
        let pool = Thread.Executor.Sharded(.init(count: 2))
        #expect(pool.isIsolatingCurrentContext() == false)
        pool.shutdown()
    }

    @Test(.hang)
    func `isIsolatingCurrentContext returns true from shard thread`() async {
        let pool = Thread.Executor.Sharded(.init(count: 2))
        let shard = pool.next()

        let result = await Task(executorPreference: shard) {
            pool.isIsolatingCurrentContext()
        }.value

        #expect(result == true)
        pool.shutdown()
    }

    @Test
    func `isIsolatingCurrentContext returns false after shutdown`() {
        let pool = Thread.Executor.Sharded(.init(count: 2))
        pool.shutdown()
        #expect(pool.isIsolatingCurrentContext() == false)
    }
}

extension Thread.Executor.Sharded.Test.Integration {
    @Test
    func `round-robin distributes across executors`() {
        let pool = Thread.Executor.Sharded(.init(count: 2))

        let e1 = pool.next()
        let e2 = pool.next()
        let e3 = pool.next()
        let e4 = pool.next()

        let ref1 = ObjectIdentifier(e1)
        let ref2 = ObjectIdentifier(e2)
        let ref3 = ObjectIdentifier(e3)
        let ref4 = ObjectIdentifier(e4)

        #expect(ref1 != ref2)
        #expect(ref1 == ref3)
        #expect(ref2 == ref4)

        pool.shutdown()
    }

    @Test(.hang)
    func `tasks on different executors run independently`() async {
        let pool = Thread.Executor.Sharded(.init(count: 2))

        let e1 = pool.executor(at: 0)
        let e2 = pool.executor(at: 1)

        let result1 = await Task(executorPreference: e1) { 1 }.value
        let result2 = await Task(executorPreference: e2) { 2 }.value

        #expect(result1 == 1)
        #expect(result2 == 2)

        pool.shutdown()
    }
}

extension Thread.Executor.Sharded.Test.Unit {

    private static func names(_ options: Kernel.Thread.Spawn.Options) async -> [Swift.String?] {
        let pool = Thread.Executor.Sharded(.init(count: 2, thread: options))
        var names: [Swift.String?] = []
        for index in 0..<2 {
            let shard = pool.executor(at: Index(Ordinal(UInt(index))))
            names.append(await Task(executorPreference: shard) { Kernel.Thread.Test.name() }.value)
        }
        pool.shutdown()
        return names
    }

    @Test(.hang)
    func `each shard has the given name with its position`() async {
        #expect(await Self.names(.init(name: "shard")) == ["shard-0", "shard-1"])
    }

    @Test(.hang)
    func `an executor made without options names its threads sharded`() async {
        #expect(await Self.names(.init()) == ["sharded-0", "sharded-1"])
    }
}

extension Thread.Executor.Sharded.Test.Unit {

    @Test(.hang, .bug("https://github.com/rule-codes/Issues/issues/428"))
    func `a pool drains while one of its shards still runs a job and no other takes any`() async {
        let pool = Thread.Executor.Sharded(.init(count: 2))
        let started = Thread.Gate()
        let release = Thread.Gate()
        let job = Task(executorPreference: pool.executor(at: 1)) {
            started.open()
            release.wait()
        }
        started.wait()
        let shutdown = Task.detached { pool.shutdown() }
        await Thread.Executor.Test.Order.until(polling: ContinuousClock()) { pool.runtime != .running }
        #expect(pool.runtime == .draining)
        release.open()
        await job.value
        await shutdown.value
        #expect(pool.runtime == .terminated)
    }
}
