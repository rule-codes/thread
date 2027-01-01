import Either
import Kernel_Test_Support
import Kernel_Thread
import Standard_Library_Extensions_Test_Support
import Testing

@testable import Thread

extension Thread.Actor {
    @Suite struct Test {}
}

private final class Tally {
    var count = 0
}

private func increment(_ tally: Tally, on actor: isolated Thread.Actor) -> Bool? {
    tally.count += 1
    return actor.executor.isIsolatingCurrentContext()
}

extension Thread.Actor.Test {
    @Test func `the executor is read without a hop`() {
        let executor = Thread.Executor()
        let actor = Thread.Actor(executor: executor)
        #expect(actor.executor === executor)
        #expect(actor.executor.isIsolatingCurrentContext() == false)
    }

    @Test(.hang) func `an isolated function runs on the executor's thread`() async {
        let actor = Thread.Actor(executor: Thread.Executor())
        let tally = Tally()
        let onThread = await increment(tally, on: actor)
        #expect(onThread == true)
    }
}

private struct Refused: Swift.Error, Equatable {}

extension Thread.Actor.Test {
    @Test(.hang) func `run gives the operation's value from the executor's thread`() async throws {
        let actor = Thread.Actor(executor: Thread.Executor())
        let onThread = try await actor.run { actor in actor.executor.isIsolatingCurrentContext() }
        #expect(onThread == true)
        actor.executor.shutdown()
    }

    @Test(.hang) func `run throws shutdown once the executor no longer runs`() async {
        let executor = Thread.Executor()
        let actor = Thread.Actor(executor: executor)
        executor.shutdown()
        await #expect(throws: Thread.Actor.Error.shutdown) {
            try await actor.run { _ in 1 }
        }
    }

    @Test(.hang) func `a throwing run gives the operation's value, its error on the right and shutdown on the left`() async {
        let executor = Thread.Executor()
        let actor = Thread.Actor(executor: executor)
        do throws(Either<Thread.Actor.Error, Refused>) {
            #expect(try await actor.run { actor throws(Refused) in actor.executor.isIsolatingCurrentContext() } == true)
        } catch {
            Issue.record("a run that throws nothing threw \(error)")
        }
        do throws(Either<Thread.Actor.Error, Refused>) {
            _ = try await actor.run { _ throws(Refused) -> Int in throw Refused() }
            Issue.record("the operation's error was not thrown")
        } catch {
            #expect(error == .right(Refused()))
        }
        executor.shutdown()
        do throws(Either<Thread.Actor.Error, Refused>) {
            _ = try await actor.run { _ throws(Refused) -> Int in 1 }
            Issue.record("run did not throw after shutdown")
        } catch {
            #expect(error == .left(.shutdown))
        }
    }

    @Test(.hang, .bug("https://github.com/rule-codes/Issues/issues/428")) func `shutdown waits for a run that was admitted before it`() async throws {
        let executor = Thread.Executor()
        let actor = Thread.Actor(executor: executor)
        #expect(executor.hold())
        let ending = try Kernel.Thread.spawn { executor.shutdown() }
        await Thread.Executor.Test.Order.until(polling: ContinuousClock()) { executor.runtime == .draining }
        #expect(executor.hold() == false)
        let value = await Task(executorPreference: executor) { executor.isIsolatingCurrentContext() }.value
        executor.release()
        try ending.join()
        #expect(value == true)
        #expect(executor.runtime == .terminated)
        _ = actor
    }
}
