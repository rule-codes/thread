import Clock_Concurrency
import Either
import Kernel_Test_Support
import Kernel_Thread
import Testing
@testable import Thread

extension Thread.Pool {
    enum Test {
        @Suite(.timeLimit(.minutes(1))) struct Unit {}
        @Suite(.timeLimit(.minutes(1))) struct `Edge Case` {}
        @Suite(.timeLimit(.minutes(1))) struct Integration {}
    }
}

extension Thread.Pool.Test {
    enum Admission {}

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
    func `capacity rejects work beyond admitted and queued bounds`() async {
        let pool = Thread.Pool(
            .init(workers: .init(1), admitted: .init(UInt(1)), queued: .init(UInt(1)))
        )
        let started = Thread.Gate()
        let release = Thread.Gate()

        let first = Task { () -> Int? in
            do throws(Thread.Pool.Error) {
                return try await pool.run {
                    started.open()
                    release.wait()
                    return 1
                }
            } catch {
                Issue.record("First operation failed: \(error)")
                return nil
            }
        }
        #expect(await started.opened(within: .seconds(5)))

        let second = Task { () -> Int? in
            do throws(Thread.Pool.Error) {
                return try await pool.run { 2 }
            } catch {
                Issue.record("Second operation failed: \(error)")
                return nil
            }
        }
        await Thread.Pool.Test.Admission.wait(in: pool)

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
        let started = Thread.Gate()
        let release = Thread.Gate()
        let finished = Thread.Gate()
        let census = Kernel.Thread.Test.Harness(0)

        let request = Task { () -> Thread.Pool.Error? in
            defer { finished.open() }
            do throws(Thread.Pool.Error) {
                _ = try await pool.run {
                    started.open()
                    release.wait()
                    return Thread.Pool.Test.Resource(census)
                }
                return nil
            } catch {
                return error
            }
        }

        #expect(await started.opened(within: .seconds(5)))
        request.cancel()
        #expect(await finished.opened(within: .seconds(5)))
        #expect(await request.value == .cancelled)
        #expect(census.withLock { $0 } == 0)

        release.open()
        pool.shutdown()
        #expect(census.withLock { $0 } == 1)
    }

    @Test
    func `timeout uses the total budget including admission`() async {
        let clock = Clock.Test()
        let pool = Thread.Pool(
            .init(
                workers: .init(1),
                admitted: .init(UInt(1)),
                queued: .init(UInt(1)),
                clock: Clock.`Any`(clock)
            )
        )
        let firstStarted = Thread.Gate()
        let firstRelease = Thread.Gate()
        let secondStarted = Thread.Gate()
        let secondRelease = Thread.Gate()
        let secondFinished = Thread.Gate()

        let first = Task { () -> Int? in
            do throws(Thread.Pool.Error) {
                return try await pool.run {
                    firstStarted.open()
                    firstRelease.wait()
                    return 1
                }
            } catch {
                Issue.record("First operation failed: \(error)")
                return nil
            }
        }
        #expect(await firstStarted.opened(within: .seconds(5)))

        let second = Task { () -> Thread.Pool.Error? in
            defer { secondFinished.open() }
            do throws(Thread.Pool.Error) {
                _ = try await pool.run(timeout: .milliseconds(600)) {
                    secondStarted.open()
                    secondRelease.wait()
                    return 2
                }
                return nil
            } catch {
                return error
            }
        }
        await Thread.Pool.Test.Admission.wait(in: pool)
        await clock.advance(by: .milliseconds(300))
        firstRelease.open()
        #expect(await secondStarted.opened(within: .seconds(5)))

        await clock.advance(by: .milliseconds(300))
        #expect(await secondFinished.opened(within: .seconds(5)))
        #expect(await second.value == .timeout)
        secondRelease.open()
        let value = await first.value
        #expect(value == 1)
        pool.shutdown()
    }

    @Test
    func `timeout rejects queued work and releases its reservation`() async {
        let clock = Clock.Test()
        let pool = Thread.Pool(
            .init(
                workers: .init(1),
                admitted: .init(UInt(1)),
                queued: .init(UInt(1)),
                clock: Clock.`Any`(clock)
            )
        )
        let firstStarted = Thread.Gate()
        let firstRelease = Thread.Gate()
        let secondStarted = Thread.Gate()
        let secondFinished = Thread.Gate()

        let first = Task { () -> Int? in
            do throws(Thread.Pool.Error) {
                return try await pool.run {
                    firstStarted.open()
                    firstRelease.wait()
                    return 1
                }
            } catch {
                Issue.record("First operation failed: \(error)")
                return nil
            }
        }
        #expect(await firstStarted.opened(within: .seconds(5)))

        let second = Task { () -> Thread.Pool.Error? in
            defer { secondFinished.open() }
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
        await Thread.Pool.Test.Admission.wait(in: pool)

        await clock.advance(by: .milliseconds(100))
        #expect(await secondFinished.opened(within: .seconds(5)))
        #expect(await second.value == .timeout)
        #expect(!secondStarted.isOpen)

        let third = Task { () -> Int? in
            do throws(Thread.Pool.Error) {
                return try await pool.run { 3 }
            } catch {
                Issue.record("Third operation failed: \(error)")
                return nil
            }
        }
        await Thread.Pool.Test.Admission.wait(in: pool)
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
        let started = Thread.Gate()
        let release = Thread.Gate()

        let request = Task { () -> Bool in
            do throws(Either<Thread.Pool.Error, Thread.Pool.Test.Failure>) {
                _ = try await pool.run { () throws(Thread.Pool.Test.Failure) -> Int in
                    started.open()
                    release.wait()
                    return 1
                }
                return false
            } catch {
                guard case .left(.cancelled) = error else { return false }
                return true
            }
        }
        #expect(await started.opened(within: .seconds(5)))
        request.cancel()

        #expect(await request.value)
        release.open()
        pool.shutdown()
    }

    @Test
    func `cancellation rejects queued work and releases its reservation`() async {
        let pool = Thread.Pool(
            .init(workers: .init(1), admitted: .init(UInt(1)), queued: .init(UInt(1)))
        )
        let firstStarted = Thread.Gate()
        let firstRelease = Thread.Gate()
        let secondStarted = Thread.Gate()
        let secondFinished = Thread.Gate()

        let first = Task { () -> Int? in
            do throws(Thread.Pool.Error) {
                return try await pool.run {
                    firstStarted.open()
                    firstRelease.wait()
                    return 1
                }
            } catch {
                Issue.record("First operation failed: \(error)")
                return nil
            }
        }
        #expect(await firstStarted.opened(within: .seconds(5)))

        let second = Task { () -> Thread.Pool.Error? in
            defer { secondFinished.open() }
            do throws(Thread.Pool.Error) {
                _ = try await pool.run {
                    secondStarted.open()
                    return 2
                }
                return nil
            } catch {
                return error
            }
        }
        await Thread.Pool.Test.Admission.wait(in: pool)
        second.cancel()

        #expect(await secondFinished.opened(within: .seconds(5)))
        #expect(await second.value == .cancelled)
        #expect(!secondStarted.isOpen)

        let third = Task { () -> Int? in
            do throws(Thread.Pool.Error) {
                return try await pool.run { 3 }
            } catch {
                Issue.record("Third operation failed: \(error)")
                return nil
            }
        }
        await Thread.Pool.Test.Admission.wait(in: pool)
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
        let started = Thread.Gate()
        let release = Thread.Gate()
        let requestFinished = Thread.Gate()
        let shutdownFinished = Thread.Gate()

        let request = Task { () -> Thread.Pool.Error? in
            defer { requestFinished.open() }
            do throws(Thread.Pool.Error) {
                _ = try await pool.run {
                    started.open()
                    release.wait()
                    return 1
                }
                return nil
            } catch {
                return error
            }
        }
        #expect(await started.opened(within: .seconds(5)))

        let shutdown = Task.detached {
            pool.shutdown()
            shutdownFinished.open()
        }

        #expect(await requestFinished.opened(within: .seconds(5)))
        #expect(await request.value == .shutdown)
        #expect(!(await shutdownFinished.opened(within: .milliseconds(200))))

        release.open()
        #expect(await shutdownFinished.opened(within: .seconds(5)))
        await shutdown.value
    }

    @Test
    func `shutdown rejects queued work without executing it`() async {
        let pool = Thread.Pool(
            .init(workers: .init(1), admitted: .init(UInt(1)), queued: .init(UInt(1)))
        )
        let firstStarted = Thread.Gate()
        let firstRelease = Thread.Gate()
        let firstFinished = Thread.Gate()
        let secondStarted = Thread.Gate()
        let secondFinished = Thread.Gate()
        let shutdownFinished = Thread.Gate()

        let first = Task { () -> Thread.Pool.Error? in
            defer { firstFinished.open() }
            do throws(Thread.Pool.Error) {
                _ = try await pool.run {
                    firstStarted.open()
                    firstRelease.wait()
                    return 1
                }
                return nil
            } catch {
                return error
            }
        }
        #expect(await firstStarted.opened(within: .seconds(5)))

        let second = Task { () -> Thread.Pool.Error? in
            defer { secondFinished.open() }
            do throws(Thread.Pool.Error) {
                _ = try await pool.run {
                    secondStarted.open()
                    return 2
                }
                return nil
            } catch {
                return error
            }
        }
        await Thread.Pool.Test.Admission.wait(in: pool)

        let shutdown = Task.detached {
            pool.shutdown()
            shutdownFinished.open()
        }

        #expect(await firstFinished.opened(within: .seconds(5)))
        #expect(await secondFinished.opened(within: .seconds(5)))
        #expect(await first.value == .shutdown)
        #expect(await second.value == .shutdown)
        #expect(!secondStarted.isOpen)
        #expect(!(await shutdownFinished.opened(within: .milliseconds(200))))

        firstRelease.open()
        #expect(await shutdownFinished.opened(within: .seconds(5)))
        await shutdown.value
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

extension Thread.Pool.Test.Admission {
    static func wait(
        in pool: Thread.Pool
    ) async {
        for _ in 0..<500 {
            if pool.lifecycle.waiting == 1 {
                return
            }
            let interval = Task { try await Task.sleep(for: .milliseconds(10)) }
            if case .failure = await interval.result {
                Issue.record("Admission observation was cancelled")
                return
            }
        }
        Issue.record("Expected one operation waiting for admission")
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
    func `an earlier deadline fires while a later one is waited for`() async {
        let pool = Thread.Pool(
            .init(workers: .init(2), admitted: .init(UInt(2)), queued: .init(UInt(0)))
        )
        let started = Thread.Gate()
        let release = Thread.Gate()

        let later = Task { () -> Int? in
            do throws(Thread.Pool.Error) {
                return try await pool.run(timeout: .seconds(3600)) {
                    started.open()
                    release.wait()
                    return 1
                }
            } catch {
                Issue.record("Later operation failed: \(error)")
                return nil
            }
        }
        #expect(await started.opened(within: .seconds(5)))

        let failure: Thread.Pool.Error?
        do throws(Thread.Pool.Error) {
            _ = try await pool.run(timeout: .milliseconds(100)) {
                release.wait()
                return 2
            }
            failure = nil
        } catch {
            failure = error
        }
        #expect(failure == .timeout)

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
