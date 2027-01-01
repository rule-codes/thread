import Clock_Concurrency
import Kernel_Test_Support
import Standard_Library_Extensions_Test_Support
import Synchronization
import Testing

@testable import Thread

enum `Thread.Timeout Tests` {}

extension `Thread.Timeout Tests` {
    final class Count: Sendable {
        let value = Atomic<Int>(0)
        func add() { value.add(1, ordering: .relaxed) }
        var total: Int { value.load(ordering: .relaxed) }
    }

    struct Late: Clock.`Protocol`, Sendable {
        typealias Instant = Clock.Test.Instant

        let base = Clock.Test()
        let delay: Swift.Duration

        var now: Instant { base.now }

        func sleep(until deadline: Instant, tolerance: Swift.Duration?) async throws(CancellationError) {
            await Thread.Timeout.pause(delay)
            do {
                try await base.sleep(until: deadline, tolerance: tolerance)
            } catch {
                throw CancellationError()
            }
        }
    }

    @Suite(.hang)
    struct Test {
        @Test
        func `an answer that comes within the limit is what the wait gives, and the limit never expires`() async {
            let expired = Count()
            let answer = await Thread.Timeout.answer(within: .seconds(10), expired: { expired.add() }, { 42 })
            #expect(answer == 42)
            await Thread.Timeout.pause(.milliseconds(50))
            #expect(expired.total == 0)
        }

        final class Unshared {
            var value = 7
        }

        @Test
        func `an answer that is not Sendable is handed over whole`() async {
            let answer = await Thread.Timeout.answer(within: .seconds(10)) { Unshared() }
            #expect(answer?.value == 7)
        }

        @Test
        func `past the limit the wait gives nil and calls expired once, while the operation is left behind`() async {
            let (release, releasing) = AsyncStream<Void>.makeStream()
            let (expired, finished) = (Count(), Count())
            let answer = await Thread.Timeout.answer(
                within: .milliseconds(100),
                expired: { expired.add() },
                { () async -> Int in
                    for await _ in release { break }
                    finished.add()
                    return 1
                }
            )
            #expect(answer == nil)
            #expect(expired.total == 1)
            #expect(finished.total == 0)
            releasing.yield()
        }

        @Test(.bug("https://github.com/rule-codes/Issues/issues/428"))
        func `the wait gives nil only once expired has run, however long that takes`() async {
            let expired = Count()
            let answer = await Thread.Timeout.answer(
                within: .milliseconds(20),
                measured: .kernel,
                expired: {
                    Self.block(milliseconds: 50, on: ContinuousClock())
                    expired.add()
                },
                { () async -> Int in
                    await Thread.Timeout.pause(.seconds(30))
                    return 1
                }
            )
            #expect(answer == nil)
            #expect(expired.total == 1)
        }

        @Test
        func `past the limit the wait returns while the operation still runs, and it runs on to its end`() async {
            let (release, releasing) = AsyncStream<Void>.makeStream()
            let (ended, ending) = AsyncStream<Void>.makeStream()
            let finished = Count()
            let answer = await Thread.Timeout.answer(within: .milliseconds(50)) { () async -> Int in
                for await _ in release { break }
                finished.add()
                ending.yield()
                return 1
            }
            #expect(answer == nil)
            #expect(finished.total == 0)
            releasing.yield()
            var iterator = ended.makeAsyncIterator()
            await iterator.next()
            #expect(finished.total == 1)
        }

        @Test
        func `a limit of no time ends the wait at once and starts nothing`() async {
            let (expired, started) = (Count(), Count())
            let answer = await Thread.Timeout.answer(
                within: .zero,
                expired: { expired.add() },
                { () async -> Int in
                    started.add()
                    return 1
                }
            )
            await Thread.Timeout.pause(.milliseconds(50))
            #expect(answer == nil)
            #expect(expired.total == 1)
            #expect(started.total == 0)
        }

        @Test
        func `a cancelled wait ends at once with nil and does not call expired`() async {
            let expired = Count()
            let waiting = Task {
                await Thread.Timeout.answer(
                    within: .seconds(30),
                    expired: { expired.add() },
                    { () async -> Int in
                        await Thread.Timeout.pause(.seconds(5))
                        return 1
                    }
                )
            }
            await Thread.Timeout.pause(.milliseconds(50))
            waiting.cancel()
            #expect(await waiting.value == nil)
            #expect(expired.total == 0)
        }

        @Test(.bug("https://github.com/rule-codes/Issues/issues/428"))
        func `an operation that blocks the thread of its executor does not hold the limit up`() async {
            let executor = Thread.Executor()
            let answer = await Thread.Timeout.answer(within: .milliseconds(100), on: executor) { () -> Int in
                Self.block(milliseconds: 1_000, on: ContinuousClock())
                return 1
            }
            #expect(answer == nil)
        }

        nonisolated static func block<Source: _Concurrency.Clock<Duration>>(milliseconds: Int, on clock: Source) {
            let until = clock.now.advanced(by: .milliseconds(milliseconds))
            while clock.now < until {}
        }

        @Test
        func `a timer fires once after its time, and cancelling it first stops it`() async {
            let (fired, stopped) = (Count(), Count())
            let firing = Thread.Timeout.Timer(after: .milliseconds(20)) { fired.add() }
            let stopping = Thread.Timeout.Timer(after: .milliseconds(20)) { stopped.add() }
            #expect(stopping.cancel())
            await Thread.Timeout.pause(.milliseconds(200))
            #expect(fired.total == 1 && firing.fired)
            #expect(!firing.cancel())
            #expect(stopped.total == 0 && !stopping.fired)
            #expect(!stopping.cancel())
        }

        @Test(.bug("https://github.com/rule-codes/Issues/issues/428"))
        func `a pause lasts its time, no time is no wait, and a cancelled pause ends at once`() async {
            var started = ContinuousClock.now
            await Thread.Timeout.pause(.milliseconds(100))
            #expect(ContinuousClock.now - started >= .milliseconds(90))
            started = ContinuousClock.now
            await Thread.Timeout.pause(.zero)
            #expect(ContinuousClock.now - started < .milliseconds(50))
            let pausing = Task { await Thread.Timeout.pause(.seconds(30)) }
            started = ContinuousClock.now
            await Thread.Timeout.pause(.milliseconds(20))
            pausing.cancel()
            await pausing.value
            #expect(ContinuousClock.now - started < .seconds(20))
        }

        @Test(arguments: [Swift.Duration.zero, .milliseconds(50)])
        func `a limit kept on a clock passes when the clock reaches it, and not before`(armedAfter delay: Swift.Duration) async throws {
            let (clock, expired) = (Late(delay: delay), Count())
            let waiting = Task {
                await Thread.Timeout.answer(
                    within: .milliseconds(200),
                    clock: clock,
                    on: Thread.Executor(),
                    expired: { expired.add() },
                    { () -> Int in
                        await Thread.Timeout.pause(.seconds(30))
                        return 1
                    }
                )
            }
            try await clock.base.asleep()
            await clock.base.advance(by: .milliseconds(199))
            #expect(expired.total == 0)
            await clock.base.advance(by: .milliseconds(1))
            #expect(expired.total == 1)
            #expect(await waiting.value == nil)
        }

        @Test(.bug("https://github.com/rule-codes/Issues/issues/428"), arguments: [Swift.Duration(attoseconds: .max), .seconds(Int64.max)])
        func `a limit longer than a clock can count does not end the wait`(limit: Swift.Duration) async {
            let clock = Clock.Test()
            await clock.advance(by: .seconds(1))
            #expect(await Thread.Timeout.answer(within: limit, { 42 }) == 42)
            #expect(await Thread.Timeout.answer(within: limit, clock: clock, on: Thread.Executor(), { 42 }) == 42)
            #expect(await Thread.Timeout.answer(within: limit, clock: ContinuousClock(), on: Thread.Executor(), { 42 }) == 42)
        }

        @Test
        func `a limit within reach stays itself, and one past it is the longest`() {
            #expect(Thread.Timeout.reachable(.seconds(-1)) == .zero)
            #expect(Thread.Timeout.reachable(.zero) == .zero)
            #expect(Thread.Timeout.reachable(.seconds(3600)) == .seconds(3600))
            #expect(Thread.Timeout.reachable(Thread.Timeout.longest) == Thread.Timeout.longest)
            #expect(Thread.Timeout.reachable(Thread.Timeout.longest + .nanoseconds(1)) == Thread.Timeout.longest)
        }

        @Test
        func `a timer waits before its first job, not after it`() async {
            let executor = Thread.Executor()
            let earlier = executor.hops.capture()
            let relay = Thread.Timeout.Timer.Relay(executor: executor, delay: .seconds(3600))
            let fired = Count()
            let task = Task(executorPreference: relay) { fired.add() }
            await Task(executorPreference: executor) {}.value
            #expect(executor.hops.since(earlier) == 2)
            #expect(fired.total == 0)
            executor.loop.holds.wrappingAdd(1, ordering: .sequentiallyConsistent)
            let shutdown = Task.detached { executor.shutdown() }
            await task.value
            executor.loop.holds.wrappingSubtract(1, ordering: .sequentiallyConsistent)
            executor.loop.inbox.wake()
            await shutdown.value
            #expect(fired.total == 1)
        }

        @Test(.bug("https://github.com/rule-codes/Issues/issues/428"))
        func `an answer before a clock's limit cancels the sleep that kept the limit`() async {
            let clock = Thread.Pool.Test.Heard()
            let answer = await Thread.Timeout.answer(within: .seconds(1), clock: clock, on: Thread.Executor()) {
                do { try await clock.base.asleep(until: clock.now.advanced(by: .seconds(1))) } catch {}
                return 42
            }
            #expect(answer == 42)
            await Thread.Executor.Test.Order.until(polling: ContinuousClock()) { clock.cancelled.withLock { $0 } == 1 }
            #expect(clock.cancelled.withLock { $0 } == 1)
        }

        @Test
        func `an answer before a clock's limit is given, and the limit is disarmed`() async {
            let (clock, expired) = (Clock.Test(), Count())
            let answer = await Thread.Timeout.answer(within: .milliseconds(200), clock: clock, on: Thread.Executor(), expired: { expired.add() }, { 42 })
            #expect(answer == 42)
            await clock.run()
            #expect(expired.total == 0)
        }
    }
}
