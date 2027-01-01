import Executor
import Kernel_Test_Support
import Kernel_Thread
import Standard_Library_Extensions_Test_Support
import Testing

@testable import Thread

@Suite(.hang)
struct `Thread.Executor.Idle Tests` {

    private static func instant(_ seconds: Int64) -> Clock.Continuous.Instant {
        .init(offset: .seconds(seconds))
    }

    private static func reclaiming(
        after period: Swift.Duration,
        _ count: Kernel.Thread.Test.Box<Int>
    ) -> (executor: Thread.Executor, reclaims: AsyncStream<Bool>.Iterator) {
        let (stream, continuation) = AsyncStream.makeStream(of: Bool.self)
        let executor = Thread.Executor(
            idle: .init(period: period) {
                count.withLock { $0 += 1 }
                continuation.yield(Thread.Executor.Current.slot.value != nil)
            }
        )
        return (executor, stream.makeAsyncIterator())
    }

    @Test
    func `an idle period is over a period after it was first seen, and only once for the work before it`() {
        var idle = Thread.Executor.Idle.State()
        idle.ran()

        let over1 = idle.isOver(at: Self.instant(10), after: .seconds(1))
        #expect(!over1)
        #expect(idle.due == .at(Self.instant(11)))
        let over2 = idle.isOver(at: Self.instant(10), after: .seconds(1))
        #expect(!over2)
        #expect(idle.due == .at(Self.instant(11)))
        let over3 = idle.isOver(at: Self.instant(11), after: .seconds(1))
        #expect(over3)

        #expect(!idle.hasRun)
        #expect(idle.due == .never)
    }

    @Test
    func `a job within the period starts the period again`() {
        var idle = Thread.Executor.Idle.State()
        idle.ran()
        let over4 = idle.isOver(at: Self.instant(10), after: .seconds(5))
        #expect(!over4)

        idle.ran()

        #expect(idle.due == .never)
        let over5 = idle.isOver(at: Self.instant(14), after: .seconds(5))
        #expect(!over5)
        let over6 = idle.isOver(at: Self.instant(15), after: .seconds(5))
        #expect(!over6)
        let over7 = idle.isOver(at: Self.instant(19), after: .seconds(5))
        #expect(over7)
    }

    @Test
    func `a loop that ran no job has nothing to wait for`() {
        let idle = Thread.Executor.Idle.State()

        #expect(!idle.hasRun)
        #expect(idle.due == .never)
    }

    @Test
    func `a loop reclaims on its own thread after each stretch of work`() async {
        let count = Kernel.Thread.Test.Box(0)
        var (executor, reclaims) = Self.reclaiming(after: .zero, count)

        await Task(executorPreference: executor) {}.value
        #expect(await reclaims.next() == true)
        await Task(executorPreference: executor) {}.value
        #expect(await reclaims.next() == true)

        executor.shutdown()
        #expect(count.withLock { $0 } == 2)
    }

    @Test(.bug("https://github.com/rule-codes/Issues/issues/428"))
    func `a timed job due before the period ends runs, and shutdown reclaims nothing`() async {
        let count = Kernel.Thread.Test.Box(0)
        let (executor, _) = Self.reclaiming(after: .seconds(3600), count)

        await Task(executorPreference: executor) {}.value
        let hand = Thread.Executor.Test.Hand { job in
            executor.enqueue(ExecutorJob(job), after: .milliseconds(10), clock: ContinuousClock())
        }
        await Task(executorPreference: hand) {}.value

        executor.shutdown()
        #expect(count.withLock { $0 } == 0)
    }

    @Test
    func `a loop that ran no job reclaims nothing`() {
        let count = Kernel.Thread.Test.Box(0)
        let (executor, _) = Self.reclaiming(after: .zero, count)

        executor.shutdown()

        #expect(count.withLock { $0 } == 0)
    }
}
