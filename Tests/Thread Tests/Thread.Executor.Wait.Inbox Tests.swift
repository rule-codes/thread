import Stack_Atomic
import Standard_Library_Extensions_Test_Support
import Testing

@testable import Thread

@Suite(.hang)
struct `Thread.Executor.Wait.Inbox Tests` {

    private final class Holder: Sendable {
        private let inbox = Thread.Executor.Wait.Inbox()

        func push(_ job: UnownedJob) -> Bool { inbox.push(job) }

        func push(_ node: Thread.Executor.Timed.Node) -> Bool { inbox.push(node) }

        func close() -> Bool { inbox.close() }

        func take() -> [UnownedJob] {
            var jobs = inbox.jobs.take()
            var taken: [UnownedJob] = []
            while let link = jobs.next() { taken.append(link.job) }
            return taken
        }
    }

    @Test(.bug("https://github.com/rule-codes/Issues/issues/428"))
    func `a timed job that comes when only jobs without a time are still taken runs among them`() async {
        let holder = Holder()
        let untimed = Thread.Executor.Test.Hand { #expect(holder.push($0)) }
        let first = Task(executorPreference: untimed) { 1 }
        #expect(holder.close() == false)
        let timed = Thread.Executor.Test.Hand { job in
            let node = Thread.Executor.Timed.Node(job: job, instant: .init(after: .seconds(60), clock: ContinuousClock()), tolerance: .zero)
            #expect(holder.push(node))
        }
        let second = Task(executorPreference: timed) { 2 }

        let jobs = holder.take()
        #expect(jobs.count == 2)
        guard jobs.count == 2 else { return }
        unsafe jobs[0].runSynchronously(on: untimed.asUnownedTaskExecutor())
        unsafe jobs[1].runSynchronously(on: timed.asUnownedTaskExecutor())
        #expect(await first.value == 1)
        #expect(await second.value == 2)
        #expect(holder.close())
    }
}
