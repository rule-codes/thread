import Synchronization
import Testing

@testable import Thread

@Suite(.timeLimit(.minutes(1)))
struct `Thread.Executor.Wait.Condvar Tests` {

    @Test
    func `a wake ends the wait of a thread long before its deadline`() async {
        let condvar = Thread.Executor.Wait.Condvar()
        let waiting = Atomic<Bool>(false)
        let executor = Thread.Executor()
        let waiter = Task(executorPreference: executor) {
            condvar.withLock {
                waiting.store(true, ordering: .releasing)
                return condvar.wait(until: .at(.init(offset: Clock.Continuous.now.offset + .seconds(50))))
            }
        }
        await Thread.Executor.Test.Order.until { waiting.load(ordering: .acquiring) }
        condvar.withLock {}
        condvar.wake()
        #expect(await waiter.value)
        executor.shutdown()
    }

    @Test
    func `a wait that nobody wakes ends at its deadline`() {
        let condvar = Thread.Executor.Wait.Condvar()
        #expect(condvar.withLock { condvar.wait(until: .at(Clock.Continuous.now)) } == false)
    }
}
