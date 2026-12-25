import Synchronization
import Testing

@testable import Thread

extension `Thread.Timeout Tests` {
    @Suite(.timeLimit(.minutes(1)))
    struct `Measured by the kernel` {
        @Test
        func `a pause the kernel measures lasts its limit`() async {
            let clock = ContinuousClock()
            let start = clock.now
            await Thread.Timeout.pause(.milliseconds(100), measured: .kernel)
            #expect(clock.now - start >= .milliseconds(100))
        }

        @Test
        func `an answer within a limit the kernel measures is what the wait gives, and the limit never expires`() async {
            await Thread.Executor.Test.Turn.exit.take()
            defer { Thread.Executor.Test.Turn.exit.give() }

            await #expect(processExitsWith: .success) {
                let expired = `Thread.Timeout Tests`.Count()
                let answer = await Thread.Timeout.answer(within: .milliseconds(200), measured: .kernel, expired: { expired.add() }, { 42 })
                #expect(answer == 42)
                await Thread.Timeout.pause(.milliseconds(300), measured: .kernel)
                #expect(expired.total == 0)
            }
        }

        @Test
        func `an answer that never comes ends at a limit the kernel measures`() async {
            let expired = Count()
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
    }
}
