import Standard_Library_Extensions_Test_Support
import Synchronization
import Testing

@testable import Thread

enum `Thread.Watch Tests` {}

extension `Thread.Watch Tests` {
    final class Count: Sendable {
        let value = Atomic<Int>(0)
        let first = Thread.Gate()
        func add() {
            value.add(1, ordering: .relaxed)
            first.open()
        }
        var total: Int { value.load(ordering: .relaxed) }
    }

    @Suite(.hang)
    struct Test {
        @Test
        func `an executor that runs nothing calls the action once`() async {
            let executor = Thread.Executor()
            let blocked = Thread.Gate()
            let stalls = Count()
            Task(executorPreference: executor) { blocked.wait() }
            let watch = Thread.Watch(executor, every: .milliseconds(10), within: .milliseconds(50)) { _ in stalls.add() }
            #expect(stalls.first.wait(timeout: .seconds(10)))
            await Thread.Timeout.pause(.milliseconds(200))
            #expect(stalls.total == 1)
            watch.end()
            blocked.open()
            executor.shutdown()
        }

        @Test
        func `an executor that keeps running work never calls the action`() async {
            let executor = Thread.Executor()
            let stalls = Count()
            let watch = Thread.Watch(executor, every: .milliseconds(5), within: .milliseconds(50)) { _ in stalls.add() }
            await Thread.Timeout.pause(.milliseconds(300))
            #expect(stalls.total == 0)
            watch.end()
            executor.shutdown()
        }

        @Test
        func `a watch that ends calls no action, also for an executor that runs nothing`() async {
            let executor = Thread.Executor()
            let blocked = Thread.Gate()
            let stalls = Count()
            Task(executorPreference: executor) { blocked.wait() }
            let watch = Thread.Watch(executor, every: .milliseconds(10), within: .milliseconds(200)) { _ in stalls.add() }
            watch.end()
            await Thread.Timeout.pause(.milliseconds(400))
            #expect(stalls.total == 0)
            blocked.open()
            executor.shutdown()
        }

        @Test
        func `an executor may shut down as soon as its watch has ended`() async {
            for _ in 0..<2000 {
                let executor = Thread.Executor()
                let watch = Thread.Watch(executor, every: .nanoseconds(1), within: .seconds(30)) { _ in }
                await Thread.Timeout.pause(.microseconds(50))
                watch.end()
                executor.shutdown()
            }
        }
    }
}

extension `Thread.Watch Tests`.Test {
    @Test
    func `an executor that stops only after a while is reported too`() async {
        let executor = Thread.Executor()
        let blocked = Thread.Gate()
        let stalls = `Thread.Watch Tests`.Count()
        let watch = Thread.Watch(executor, every: .milliseconds(1), within: .seconds(1)) { _ in stalls.add() }
        await Thread.Timeout.pause(.milliseconds(100))
        #expect(stalls.total == 0)
        Task(executorPreference: executor) { blocked.wait() }
        #expect(stalls.first.wait(timeout: .seconds(10)))
        watch.end()
        blocked.open()
        executor.shutdown()
    }

    @Test
    func `a watch that nobody holds any more has ended`() {
        let executor = Thread.Executor()
        let latch = Thread.Watch(executor, every: .seconds(30), within: .seconds(30)) { _ in }.latch
        #expect(latch.ended.isOpen)
        latch.end()
        executor.shutdown()
    }
}
