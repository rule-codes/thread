import Testing
// The only import: `Kernel.Thread.Executor` is in reach of a client that depends on `Thread Actor` alone.
import Thread_Actor

extension Kernel.Thread.Actor {
    @Suite struct Test {}
}

/// Not Sendable.
private final class Tally {
    var count = 0
}

private func increment(_ tally: Tally, on actor: isolated Kernel.Thread.Actor) -> Bool? {
    tally.count += 1
    return actor.executor.isIsolatingCurrentContext()
}

extension Kernel.Thread.Actor.Test {
    @Test func `the executor is read without a hop`() {
        let executor = Kernel.Thread.Executor()
        let actor = Kernel.Thread.Actor(executor: executor)
        // Synchronous, from outside the actor and outside the module.
        #expect(actor.executor === executor)
        #expect(actor.executor.isIsolatingCurrentContext() == false)
    }

    @Test func `an isolated function runs on the executor's thread`() async {
        let actor = Kernel.Thread.Actor(executor: Kernel.Thread.Executor())
        let tally = Tally()
        let onThread = await increment(tally, on: actor)
        #expect(onThread == true)
    }
}
