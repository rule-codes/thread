import Clock_Concurrency
import Either
import Kernel_Test_Support
import Kernel_Thread
import Standard_Library_Extensions_Test_Support
import Testing
@testable import Thread

extension Thread.Pool {
    enum Test {
        @Suite(.hang) struct Unit {}
        @Suite(.hang) struct `Edge Case` {}
        @Suite(.hang) struct Integration {}
    }
}

extension Thread.Pool.Test {
    struct Failure: Swift.Error, Equatable {}

    struct Resource: ~Copyable {
        let census: Kernel.Thread.Test.Harness<Int>

        init(_ census: Kernel.Thread.Test.Harness<Int>) {
            self.census = census
        }

        deinit {
            census.update { $0 += 1 }
        }
    }
}

extension Thread.Pool.Test.Unit {
    @Test
    func `custom bounds are accepted`() {
        let pool = Thread.Pool(
            .init(workers: .init(2), admitted: .init(UInt(2)), queued: .init(UInt(3)))
        )
        pool.shutdown()
    }

    @Test
    func `a pool that admits nothing refuses each run for its capacity`() async {
        let pool = Thread.Pool(.init(workers: 1, admitted: 0, queued: 4))
        await #expect(throws: Thread.Pool.Error.capacity) { try await pool.run { 1 } }
        pool.shutdown()
    }

    @Test
    func `bounds past the largest Int, and no workers, give a pool that runs`() async throws {
        let pool = Thread.Pool(.init(workers: 0, admitted: .init(UInt.max), queued: .init(UInt.max)))
        #expect(try await pool.run { 42 } == 42)
        pool.shutdown()
    }

    @Test(.bug("https://github.com/rule-codes/Issues/issues/428"), arguments: [Swift.Duration(attoseconds: .max), .seconds(Int64.max)])
    func `a timeout longer than a clock can count does not end the wait`(timeout: Swift.Duration) async throws {
        let clock = Clock.Test()
        await clock.advance(by: .seconds(1))
        for clock in [Clock.`Any`<Swift.Duration>(clock), Clock.`Any`(ContinuousClock())] {
            let pool = Thread.Pool(.init(workers: 1, clock: clock))
            #expect(try await pool.run(timeout: timeout) { 42 } == 42)
            pool.shutdown()
        }
    }

    @Test(arguments: [Swift.Duration.zero, .seconds(-1), .seconds(Int64.min), Swift.Duration(attoseconds: .min)])
    func `a timeout at or below zero is over before the operation starts`(timeout: Swift.Duration) async {
        let pool = Thread.Pool(.init(workers: 1))
        let ran = Kernel.Thread.Test.Box(0)
        await #expect(throws: Thread.Pool.Error.timeout) {
            try await pool.run(timeout: timeout) { ran.withLock { $0 += 1 } }
        }
        await #expect(throws: Either<Thread.Pool.Error, Thread.Pool.Test.Failure>.self) {
            try await pool.run(timeout: timeout) { () throws(Thread.Pool.Test.Failure) in
                ran.withLock { $0 += 1 }
                throw Thread.Pool.Test.Failure()
            }
        }
        pool.shutdown()
        #expect(ran.withLock { $0 } == 0)
    }

    @Test
    func `shutdown rejects new work`() async {
        let pool = Thread.Pool(.init(workers: .init(1)))
        pool.shutdown()

        do throws(Thread.Pool.Error) {
            _ = try await pool.run { 1 }
            Issue.record("Expected shutdown error")
        } catch {
            #expect(error == .shutdown)
        }
    }

    @Test
    func `throwing operation preserves its error side`() async {
        let pool = Thread.Pool(.init(workers: .init(1)))
        defer { pool.shutdown() }

        do throws(Either<Thread.Pool.Error, Thread.Pool.Test.Failure>) {
            _ = try await pool.run { () throws(Thread.Pool.Test.Failure) -> Int in
                throw Thread.Pool.Test.Failure()
            }
            Issue.record("Expected operation error")
        } catch {
            switch error {
            case .left:
                Issue.record("Expected operation error")

            case .right(let failure):
                #expect(failure == Thread.Pool.Test.Failure())
            }
        }
    }
}

extension Thread.Pool.Test.`Edge Case` {
    @Test
    func `capacity rejects work beyond admitted and queued bounds`() async throws {
        let clock = Clock.Test()
        let pool = Thread.Pool(
            .init(
                workers: .init(1),
                admitted: .init(UInt(1)),
                queued: .init(UInt(1)),
                clock: Clock.`Any`(clock)
            )
        )
        let started = Thread.Executor.Test.Signal()
        let release = Thread.Gate()

        let first = Task { () -> Int? in
            do throws(Thread.Pool.Error) {
                return try await pool.run {
                    started.send()
                    release.wait()
                    return 1
                }
            } catch {
                Issue.record("First operation failed: \(error)")
                return nil
            }
        }
        await started.wait()

        let second = Task { () -> Int? in
            do throws(Thread.Pool.Error) {
                return try await pool.run(timeout: .seconds(3600)) { 2 }
            } catch {
                Issue.record("Second operation failed: \(error)")
                return nil
            }
        }
        try await clock.asleep(until: clock.now.advanced(by: .seconds(3600)))

        do throws(Thread.Pool.Error) {
            _ = try await pool.run { 3 }
            Issue.record("Expected capacity error")
        } catch {
            #expect(error == .capacity)
        }

        release.open()
        let firstValue = await first.value
        let secondValue = await second.value
        #expect(firstValue == 1)
        #expect(secondValue == 2)
        pool.shutdown()
    }

    @Test
    func `cancellation abandons delivery and destroys a late move-only result once`() async {
        let pool = Thread.Pool(
            .init(workers: .init(1), admitted: .init(UInt(1)), queued: .init(UInt(0)))
        )
        let started = Thread.Executor.Test.Signal()
        let release = Thread.Gate()
        let census = Kernel.Thread.Test.Harness(0)

        let request = Task { () -> Thread.Pool.Error? in
            do throws(Thread.Pool.Error) {
                _ = try await pool.run {
                    started.send()
                    release.wait()
                    return Thread.Pool.Test.Resource(census)
                }
                return nil
            } catch {
                return error
            }
        }

        await started.wait()
        request.cancel()
        #expect(await request.value == .cancelled)
        #expect(census.withLock { $0 } == 0)

        release.open()
        pool.shutdown()
        #expect(census.withLock { $0 } == 1)
    }

    @Test
    func `timeout uses the total budget including admission`() async throws {
        let clock = Clock.Test()
        let pool = Thread.Pool(
            .init(
                workers: .init(1),
                admitted: .init(UInt(1)),
                queued: .init(UInt(1)),
                clock: Clock.`Any`(clock)
            )
        )
        let firstStarted = Thread.Executor.Test.Signal()
        let firstRelease = Thread.Gate()
        let secondStarted = Thread.Executor.Test.Signal()
        let secondRelease = Thread.Gate()

        let first = Task { () -> Int? in
            do throws(Thread.Pool.Error) {
                return try await pool.run {
                    firstStarted.send()
                    firstRelease.wait()
                    return 1
                }
            } catch {
                Issue.record("First operation failed: \(error)")
                return nil
            }
        }
        await firstStarted.wait()

        let second = Task { () -> Thread.Pool.Error? in
            do throws(Thread.Pool.Error) {
                _ = try await pool.run(timeout: .milliseconds(600)) {
                    secondStarted.send()
                    secondRelease.wait()
                    return 2
                }
                return nil
            } catch {
                return error
            }
        }
        try await clock.asleep(until: clock.now.advanced(by: .milliseconds(600)))
        await clock.advance(by: .milliseconds(300))
        firstRelease.open()
        await secondStarted.wait()

        await clock.advance(by: .milliseconds(300))
        #expect(await second.value == .timeout)
        secondRelease.open()
        let value = await first.value
        #expect(value == 1)
        pool.shutdown()
    }

    @Test
    func `timeout rejects queued work and releases its reservation`() async throws {
        let clock = Clock.Test()
        let pool = Thread.Pool(
            .init(
                workers: .init(1),
                admitted: .init(UInt(1)),
                queued: .init(UInt(1)),
                clock: Clock.`Any`(clock)
            )
        )
        let firstStarted = Thread.Executor.Test.Signal()
        let firstRelease = Thread.Gate()
        let secondStarted = Thread.Gate()

        let first = Task { () -> Int? in
            do throws(Thread.Pool.Error) {
                return try await pool.run {
                    firstStarted.send()
                    firstRelease.wait()
                    return 1
                }
            } catch {
                Issue.record("First operation failed: \(error)")
                return nil
            }
        }
        await firstStarted.wait()

        let second = Task { () -> Thread.Pool.Error? in
            do throws(Thread.Pool.Error) {
                _ = try await pool.run(timeout: .milliseconds(100)) {
                    secondStarted.open()
                    return 2
                }
                return nil
            } catch {
                return error
            }
        }
        try await clock.asleep(until: clock.now.advanced(by: .milliseconds(100)))

        await clock.advance(by: .milliseconds(100))
        #expect(await second.value == .timeout)
        #expect(!secondStarted.isOpen)

        let third = Task { () -> Int? in
            do throws(Thread.Pool.Error) {
                return try await pool.run(timeout: .milliseconds(100)) { 3 }
            } catch {
                Issue.record("Third operation failed: \(error)")
                return nil
            }
        }
        try await clock.asleep(until: clock.now.advanced(by: .milliseconds(100)))
        firstRelease.open()

        let firstValue = await first.value
        let thirdValue = await third.value
        #expect(firstValue == 1)
        #expect(thirdValue == 3)
        pool.shutdown()
    }

    @Test
    func `cancellation abandons the delivery of a throwing run`() async {
        let pool = Thread.Pool(.init(workers: .init(1)))
        let started = Thread.Executor.Test.Signal()
        let release = Thread.Gate()

        let request = Task { () -> Bool in
            do throws(Either<Thread.Pool.Error, Thread.Pool.Test.Failure>) {
                _ = try await pool.run { () throws(Thread.Pool.Test.Failure) -> Int in
                    started.send()
                    release.wait()
                    return 1
                }
                return false
            } catch {
                guard case .left(.cancelled) = error else { return false }
                return true
            }
        }
        await started.wait()
        request.cancel()

        #expect(await request.value)
        release.open()
        pool.shutdown()
    }

    @Test
    func `cancellation rejects queued work and releases its reservation`() async throws {
        let clock = Clock.Test()
        let pool = Thread.Pool(
            .init(
                workers: .init(1),
                admitted: .init(UInt(1)),
                queued: .init(UInt(1)),
                clock: Clock.`Any`(clock)
            )
        )
        let firstStarted = Thread.Executor.Test.Signal()
        let firstRelease = Thread.Gate()
        let secondStarted = Thread.Gate()

        let first = Task { () -> Int? in
            do throws(Thread.Pool.Error) {
                return try await pool.run {
                    firstStarted.send()
                    firstRelease.wait()
                    return 1
                }
            } catch {
                Issue.record("First operation failed: \(error)")
                return nil
            }
        }
        await firstStarted.wait()

        let second = Task { () -> Thread.Pool.Error? in
            do throws(Thread.Pool.Error) {
                _ = try await pool.run(timeout: .seconds(3600)) {
                    secondStarted.open()
                    return 2
                }
                return nil
            } catch {
                return error
            }
        }
        try await clock.asleep(until: clock.now.advanced(by: .seconds(3600)))
        second.cancel()

        #expect(await second.value == .cancelled)
        #expect(!secondStarted.isOpen)

        let third = Task { () -> Int? in
            do throws(Thread.Pool.Error) {
                return try await pool.run(timeout: .seconds(1800)) { 3 }
            } catch {
                Issue.record("Third operation failed: \(error)")
                return nil
            }
        }
        try await clock.asleep(until: clock.now.advanced(by: .seconds(1800)))
        firstRelease.open()

        let firstValue = await first.value
        let thirdValue = await third.value
        #expect(firstValue == 1)
        #expect(thirdValue == 3)
        pool.shutdown()
    }

    @Test
    func `shutdown resumes admitted requester before draining physical work`() async {
        let pool = Thread.Pool(
            .init(workers: .init(1), admitted: .init(UInt(1)), queued: .init(UInt(0)))
        )
        let started = Thread.Executor.Test.Signal()
        let release = Thread.Gate()
        let shutdownFinished = Thread.Gate()
        let drained = Thread.Gate()

        let request = Task { () -> Thread.Pool.Error? in
            do throws(Thread.Pool.Error) {
                _ = try await pool.run {
                    started.send()
                    release.wait()
                    drained.open()
                    return 1
                }
                return nil
            } catch {
                return error
            }
        }
        await started.wait()

        let shutdown = Task.detached {
            pool.shutdown()
            shutdownFinished.open()
            return drained.isOpen
        }

        #expect(await request.value == .shutdown)
        #expect(!shutdownFinished.isOpen)

        release.open()
        #expect(await shutdown.value)
    }

    @Test
    func `shutdown rejects queued work without executing it`() async throws {
        let clock = Clock.Test()
        let pool = Thread.Pool(
            .init(
                workers: .init(1),
                admitted: .init(UInt(1)),
                queued: .init(UInt(1)),
                clock: Clock.`Any`(clock)
            )
        )
        let firstStarted = Thread.Executor.Test.Signal()
        let firstRelease = Thread.Gate()
        let secondStarted = Thread.Gate()
        let shutdownFinished = Thread.Gate()
        let drained = Thread.Gate()

        let first = Task { () -> Thread.Pool.Error? in
            do throws(Thread.Pool.Error) {
                _ = try await pool.run {
                    firstStarted.send()
                    firstRelease.wait()
                    drained.open()
                    return 1
                }
                return nil
            } catch {
                return error
            }
        }
        await firstStarted.wait()

        let second = Task { () -> Thread.Pool.Error? in
            do throws(Thread.Pool.Error) {
                _ = try await pool.run(timeout: .seconds(3600)) {
                    secondStarted.open()
                    return 2
                }
                return nil
            } catch {
                return error
            }
        }
        try await clock.asleep(until: clock.now.advanced(by: .seconds(3600)))

        let shutdown = Task.detached {
            pool.shutdown()
            shutdownFinished.open()
            return drained.isOpen
        }

        #expect(await first.value == .shutdown)
        #expect(await second.value == .shutdown)
        #expect(!secondStarted.isOpen)
        #expect(!shutdownFinished.isOpen)

        firstRelease.open()
        #expect(await shutdown.value)
    }
}

extension Thread.Pool.Test.Integration {
    @Test
    func `run returns a value`() async throws(Thread.Pool.Error) {
        let pool = Thread.Pool(.init(workers: .init(2)))
        defer { pool.shutdown() }

        #expect(try await pool.run { 42 } == 42)
    }

    @Test
    func `run transfers a move-only result`() async throws(Thread.Pool.Error) {
        let pool = Thread.Pool(.init(workers: .init(1)))
        let census = Kernel.Thread.Test.Harness(0)

        do {
            let resource = try await pool.run {
                Thread.Pool.Test.Resource(census)
            }
            #expect(census.withLock { $0 } == 0)
            #expect(resource.census === census)
        }

        #expect(census.withLock { $0 } == 1)
        pool.shutdown()
    }

    @Test
    func `throwing run transfers a move-only success`() async throws(Either<
        Thread.Pool.Error, Thread.Pool.Test.Failure
    >) {
        let pool = Thread.Pool(.init(workers: .init(1)))
        let census = Kernel.Thread.Test.Harness(0)

        do {
            let resource = try await pool.run {
                () throws(Thread.Pool.Test.Failure) -> Thread.Pool.Test.Resource in
                Thread.Pool.Test.Resource(census)
            }
            #expect(census.withLock { $0 } == 0)
            #expect(resource.census === census)
        }

        #expect(census.withLock { $0 } == 1)
        pool.shutdown()
    }
}

extension Thread.Pool.Test.`Edge Case` {

    @Test
    func `timeout is measured on the clock of the options`() async {
        let pool = Thread.Pool(
            .init(workers: .init(1), clock: Clock.`Any`(Clock.Immediate()))
        )
        let release = Thread.Gate()
        let failure: Thread.Pool.Error?
        do throws(Thread.Pool.Error) {
            _ = try await pool.run(timeout: .seconds(3600)) {
                release.wait()
                return 1
            }
            failure = nil
        } catch {
            failure = error
        }
        #expect(failure == .timeout)
        release.open()
        pool.shutdown()
    }
}

extension Thread.Pool.Test.`Edge Case` {

    @Test
    func `an earlier deadline fires while a later one is waited for`() async throws {
        let clock = Clock.Test()
        let pool = Thread.Pool(
            .init(
                workers: .init(2),
                admitted: .init(UInt(2)),
                queued: .init(UInt(0)),
                clock: Clock.`Any`(clock)
            )
        )
        let started = Thread.Executor.Test.Signal()
        let release = Thread.Gate()

        let later = Task { () -> Int? in
            do throws(Thread.Pool.Error) {
                return try await pool.run(timeout: .seconds(3600)) {
                    started.send()
                    release.wait()
                    return 1
                }
            } catch {
                Issue.record("Later operation failed: \(error)")
                return nil
            }
        }
        await started.wait()
        try await clock.asleep(until: clock.now.advanced(by: .seconds(3600)))

        let earlier = Task { () -> Thread.Pool.Error? in
            do throws(Thread.Pool.Error) {
                _ = try await pool.run(timeout: .milliseconds(100)) {
                    release.wait()
                    return 2
                }
                return nil
            } catch {
                return error
            }
        }
        try await clock.asleep(until: clock.now.advanced(by: .milliseconds(100)))
        await clock.advance(by: .milliseconds(100))
        #expect(await earlier.value == .timeout)

        release.open()
        #expect(await later.value == 1)
        pool.shutdown()
    }
}

extension Thread.Pool.Test.Unit {

    @Test
    func `an operation reads the name the pool was given`() async throws {
        let pool = Thread.Pool(.init(workers: 1, thread: .init(name: "disk")))
        let name = try await pool.run { Kernel.Thread.Test.name() }
        #expect(name == "disk-0")
        pool.shutdown()
    }

    @Test
    func `a pool made without options names its threads pool`() async throws {
        let pool = Thread.Pool(.init(workers: 1))
        let name = try await pool.run { Kernel.Thread.Test.name() }
        #expect(name == "pool-0")
        pool.shutdown()
    }

    @Test
    func `an operation recurses deeper than the default stack on a larger one`() async throws {
        let pool = Thread.Pool(.init(workers: 1, thread: .init(stack: .init(size: 67_108_864))))
        let depth = try await pool.run { Thread.Executor.Test.Descent.descend(32 << 20) }
        #expect(depth > 0)
        pool.shutdown()
    }
}

extension Thread.Pool.Test {

    struct Faulty: Clock.`Protocol` {
        typealias Instant = Clock.Test.Instant

        let base = Clock.Test()
        let sleeps = Kernel.Thread.Test.Box(0)

        var now: Instant { base.now }

        func sleep(until deadline: Instant, tolerance: Swift.Duration?) async throws(CancellationError) {
            sleeps.withLock { $0 += 1 }
            throw CancellationError()
        }
    }

    struct Deaf: Clock.`Protocol` {
        typealias Instant = Clock.Test.Instant

        let base = Clock.Test()

        var now: Instant { base.now }

        func sleep(until deadline: Instant, tolerance: Swift.Duration?) async throws(CancellationError) {
            do { try await base.sleep(until: deadline, tolerance: tolerance) } catch {}
        }
    }

    final class Idle: Thread.Pool.Work {
        func start(on pool: Thread.Pool) {}
    }

    static func failure(of run: () async throws(Thread.Pool.Error) -> Void) async -> Thread.Pool.Error? {
        do throws(Thread.Pool.Error) {
            try await run()
            return nil
        } catch {
            return error
        }
    }
}

extension Thread.Pool.Test.`Edge Case` {

    @Test
    func `a run of a cancelled task starts nothing and gives its place back`() async throws {
        let pool = Thread.Pool(.init(workers: 1, admitted: 1, queued: 0))
        let started = Thread.Gate()
        let failure = await Task {
            unsafe withUnsafeCurrentTask { task in unsafe task?.cancel() }
            return await Thread.Pool.Test.failure { () async throws(Thread.Pool.Error) in
                try await pool.run { started.open() }
            }
        }.value
        #expect(failure == .cancelled)
        #expect(!started.isOpen)
        #expect(try await pool.run { 42 } == 42)
        pool.shutdown()
    }

    @Test
    func `work submitted after the pool closed is refused and gives its place back`() async throws {
        let pool = Thread.Pool(.init(workers: 1))
        try pool.lifecycle.reserve()
        #expect(pool.lifecycle.close().isEmpty)
        let work = Thread.Pool.Test.Idle()
        let failure = await withCheckedContinuation { continuation in
            let starts = pool.lifecycle.submit(
                ObjectIdentifier(work),
                .init(continuation: continuation, work: work, deadline: nil),
                cancelled: false
            )
            #expect(!starts)
        }
        #expect(failure == .shutdown)
        pool.shutdown()
    }

    @Test
    func `a later deadline waits its turn behind an earlier one`() async throws {
        let clock = Clock.Test()
        let pool = Thread.Pool(.init(workers: 1, admitted: 1, queued: 2, clock: Clock.`Any`(clock)))
        let started = Thread.Executor.Test.Signal()
        let release = Thread.Gate()
        let first = Task {
            await Thread.Pool.Test.failure { () async throws(Thread.Pool.Error) in
                try await pool.run {
                    started.send()
                    release.wait()
                }
            }
        }
        await started.wait()
        let earlier = Task {
            await Thread.Pool.Test.failure { () async throws(Thread.Pool.Error) in try await pool.run(timeout: .seconds(1)) {} }
        }
        try await clock.asleep(until: clock.now.advanced(by: .seconds(1)))
        let ended = Thread.Gate()
        let later = Task.immediate {
            let failure = await Thread.Pool.Test.failure { () async throws(Thread.Pool.Error) in
                try await pool.run(timeout: .seconds(2)) {}
            }
            ended.open()
            return failure
        }
        await clock.advance(by: .seconds(1))
        #expect(await earlier.value == .timeout)
        try await clock.asleep(until: clock.now.advanced(by: .seconds(1)))
        #expect(!ended.isOpen)
        await clock.advance(by: .seconds(1))
        #expect(await later.value == .timeout)
        release.open()
        #expect(await first.value == nil)
        pool.shutdown()
    }

    @Test
    func `a clock that fails to sleep is asked again by the next timeout`() async throws {
        let clock = Thread.Pool.Test.Faulty()
        let pool = Thread.Pool(.init(workers: 1, clock: Clock.`Any`(clock)))
        for _ in 0..<10_000 where clock.sleeps.withLock({ $0 }) < 2 {
            #expect(try await pool.run(timeout: .seconds(1)) { 42 } == 42)
        }
        #expect(clock.sleeps.withLock { $0 } >= 2)
        pool.shutdown()
    }

    @Test
    func `a replaced timer whose clock does not hear the cancellation expires nothing`() async throws {
        let clock = Thread.Pool.Test.Deaf()
        let pool = Thread.Pool(.init(workers: 2, admitted: 2, queued: 0, clock: Clock.`Any`(clock)))
        let release = Thread.Gate()
        let started = Thread.Executor.Test.Signal()
        let later = Task {
            await Thread.Pool.Test.failure { () async throws(Thread.Pool.Error) in
                try await pool.run(timeout: .seconds(2)) {
                    started.send()
                    release.wait()
                }
            }
        }
        await started.wait()
        try await clock.base.asleep(until: clock.now.advanced(by: .seconds(2)))
        let earlier = Task {
            await Thread.Pool.Test.failure { () async throws(Thread.Pool.Error) in
                try await pool.run(timeout: .seconds(1)) { release.wait() }
            }
        }
        try await clock.base.asleep(until: clock.now.advanced(by: .seconds(1)))
        release.open()
        #expect(await later.value == nil)
        #expect(await earlier.value == nil)
        pool.shutdown()
    }

    @Test
    func `a request that starts twice stops the process`() async {
        await Thread.Executor.Test.Turn.exit.take()
        defer { Thread.Executor.Test.Turn.exit.give() }

        await #expect(processExitsWith: .failure) {
            let pool = Thread.Pool(.init(workers: 1))
            let request = Thread.Pool.Request<Int, Never> { 42 }
            request.start(on: pool)
            request.start(on: pool)
            await Thread.Timeout.pause(.seconds(5))
        }
    }
}

extension Thread.Pool.Test {

    struct Heard: Clock.`Protocol` {
        typealias Instant = Clock.Test.Instant

        let base = Clock.Test()
        let cancelled = Kernel.Thread.Test.Box(0)

        var now: Instant { base.now }

        func sleep(until deadline: Instant, tolerance: Swift.Duration?) async throws(CancellationError) {
            do {
                try await base.sleep(until: deadline, tolerance: tolerance)
            } catch {
                cancelled.withLock { $0 += 1 }
                throw CancellationError()
            }
        }
    }
}

extension Thread.Pool.Test.`Edge Case` {

    @Test(.bug("https://github.com/rule-codes/Issues/issues/428"))
    func `a pool cancels the timer that an earlier deadline replaces, and its last one when it shuts down`() async throws {
        let clock = Thread.Pool.Test.Heard()
        let pool = Thread.Pool(.init(workers: 1, clock: Clock.`Any`(clock)))
        try await pool.run(timeout: .seconds(2)) {}
        try await clock.base.asleep(until: clock.now.advanced(by: .seconds(2)))
        try await pool.run(timeout: .seconds(1)) {}
        await Thread.Executor.Test.Order.until(polling: ContinuousClock()) { clock.cancelled.withLock { $0 } == 1 }
        #expect(clock.cancelled.withLock { $0 } == 1)
        try await clock.base.asleep(until: clock.now.advanced(by: .seconds(1)))
        pool.shutdown()
        await Thread.Executor.Test.Order.until(polling: ContinuousClock()) { clock.cancelled.withLock { $0 } == 2 }
        #expect(clock.cancelled.withLock { $0 } == 2)
    }

    @Test
    func `a pool that closes twice while work is queued still waits for the work that runs`() async {
        let pool = Thread.Pool(.init(workers: 1, admitted: 1, queued: 1))
        let started = Thread.Executor.Test.Signal()
        let release = Thread.Gate()
        let first = Task {
            await Thread.Pool.Test.failure { () async throws(Thread.Pool.Error) in
                try await pool.run {
                    started.send()
                    release.wait()
                }
            }
        }
        await started.wait()
        let second = Task.immediate {
            await Thread.Pool.Test.failure { () async throws(Thread.Pool.Error) in try await pool.run {} }
        }
        let deliveries = pool.lifecycle.close()
        #expect(deliveries.count == 2)
        for delivery in deliveries { delivery.end(with: .shutdown) }
        #expect(pool.lifecycle.close().isEmpty)
        #expect(await first.value == .shutdown)
        #expect(await second.value == .shutdown)
        release.open()
        pool.shutdown()
        #expect(pool.executors.runtime == .terminated)
    }

    @Test
    func `a shutdown keeps the threads until the last place that was given out comes back`() async throws {
        let pool = Thread.Pool(.init(workers: 1))
        try pool.lifecycle.reserve()
        let shutdown = Task.detached { pool.shutdown() }
        await Thread.Timeout.pause(.milliseconds(50))
        #expect(pool.executors.runtime == .running)
        let work = Thread.Pool.Test.Idle()
        let failure = await withCheckedContinuation { continuation in
            let starts = pool.lifecycle.submit(
                ObjectIdentifier(work),
                .init(continuation: continuation, work: work, deadline: nil),
                cancelled: true
            )
            #expect(!starts)
        }
        #expect(failure == .shutdown || failure == .cancelled)
        await shutdown.value
        #expect(pool.executors.runtime == .terminated)
    }
}

extension Thread.Pool.Test.`Edge Case` {
    @Test
    func `a run that returned has given its place back`() async throws(Thread.Pool.Error) {
        let pool = Thread.Pool(.init(workers: .init(1), admitted: .init(UInt(1)), queued: .init(UInt(0))))
        defer { pool.shutdown() }
        for value in 0..<10_000 {
            #expect(try await pool.run { value } == value)
        }
    }
}
