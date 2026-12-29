import Kernel_Thread
import Synchronization
import Testing

@testable import Thread

@Suite
struct `Thread.Timeout.Measure Tests` {
    @Test(.timeLimit(.minutes(1)))
    func `a pause the kernel measures lasts its limit`() async {
        let clock = ContinuousClock()
        let start = clock.now
        await Thread.Timeout.pause(.milliseconds(100), measured: .kernel)
        #expect(clock.now - start >= .milliseconds(100))
    }

    @Test(.timeLimit(.minutes(1)))
    func `an answer that never comes ends at a limit the kernel measures`() async {
        let expired = `Thread.Timeout Tests`.Count()
        let answer: Int? = await Thread.Timeout.answer(
            within: .milliseconds(100),
            measured: .kernel,
            expired: { expired.add() },
            {
                await Thread.Timeout.pause(.seconds(5))
                return 1
            }
        )
        #expect(answer == nil)
        #expect(expired.total == 1)
    }

    @Test
    func `an answer within a limit the kernel measures is what the wait gives, and the limit never expires`() async {
        await Thread.Executor.Test.Turn.exit.take()
        defer { Thread.Executor.Test.Turn.exit.give() }

        await #expect(processExitsWith: .success) {
            Thread.Executor.Test.Turn.limit(.seconds(60))
            let expired = `Thread.Timeout Tests`.Count()
            let answer = await Thread.Timeout.answer(within: .milliseconds(200), measured: .kernel, expired: { expired.add() }, { 42 })
            #expect(answer == 42)
            await Thread.Timeout.pause(.milliseconds(300), measured: .kernel)
            #expect(expired.total == 0)
        }
    }
}

extension `Thread.Timeout.Measure Tests` {
    @Test
    func `only a limit the kernel measures brings its own timer`() {
        #expect(Thread.Timeout.Measure.continuous.arm(.seconds(1)) == nil)
        #expect(Thread.Timeout.Measure.kernel.arm(.seconds(1)) != nil)
    }
}

#if !os(Windows)
    extension `Thread.Timeout.Measure Tests` {
        @Test
        func `a limit whose thread the system refuses ends at once`() throws {
            let expired = `Thread.Timeout Tests`.Count()
            let arm = try #require(Thread.Timeout.Measure.kernel.arm(.seconds(60), thread: .init(stack: .init(size: 1))))
            _ = arm { expired.add() }
            #expect(expired.total == 1)
        }
    }
#endif
