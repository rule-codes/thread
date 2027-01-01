import Executor
import Standard_Library_Extensions_Test_Support
import Testing

@testable import Thread

@Suite(.hang)
struct `Thread.Executor.Hops Tests` {

    private static func areSingle(
        _ hops: borrowing Executor::Executor.Hop.Count,
        shutdown: () -> Void,
        enqueues: @Sendable (UnownedJob) -> Void...
    ) async -> [Bool] {
        var single: [Bool] = []
        var tasks: [Task<Void, Never>] = []
        for enqueue in enqueues {
            let earlier = hops.capture()
            tasks.append(Task(executorPreference: Thread.Executor.Test.Hand(enqueue)) {})
            single.append(hops.since(earlier) == 1)
        }
        shutdown()
        for task in tasks { await task.value }
        return single
    }

    @Test(.bug("https://github.com/rule-codes/Issues/issues/428"))
    func `a job, a job after a delay and a job at an instant are one hop each on Cooperative`() async {
        let cooperative = Thread.Executor.Cooperative()
        let single = await Self.areSingle(
            cooperative.hops,
            shutdown: { cooperative.shutdown() },
            enqueues: { cooperative.enqueue(ExecutorJob($0)) },
            { cooperative.enqueue(ExecutorJob($0), after: .seconds(3600), clock: ContinuousClock()) },
            { cooperative.enqueue(ExecutorJob($0), at: .now.advanced(by: .seconds(3600)), clock: ContinuousClock()) }
        )
        #expect(single == [true, true, true])
    }

    @Test(.bug("https://github.com/rule-codes/Issues/issues/428"))
    func `a job, a job after a delay and a job at an instant are one hop each on Completion`() async {
        let completion = Thread.Executor.Completion(kernel: Thread.Executor.Completion.Test.syntheticKernel()) { _ in .continue }
        let single = await Self.areSingle(
            completion.hops,
            shutdown: { completion.shutdown() },
            enqueues: { completion.enqueue(ExecutorJob($0)) },
            { completion.enqueue(ExecutorJob($0), after: .seconds(3600), clock: ContinuousClock()) },
            { completion.enqueue(ExecutorJob($0), at: .now.advanced(by: .seconds(3600)), clock: ContinuousClock()) }
        )
        #expect(single == [true, true, true])
    }

    #if !os(Windows)
        @Test(.bug("https://github.com/rule-codes/Issues/issues/428"))
        func `a job, a job after a delay and a job at an instant are one hop each on Polling`() async {
            let polling = Thread.Executor.Polling(source: Thread.Executor.Polling.Test.syntheticSource()) { _ in .continue }
            let single = await Self.areSingle(
                polling.hops,
                shutdown: { polling.shutdown() },
                enqueues: { polling.enqueue(ExecutorJob($0)) },
                { polling.enqueue(ExecutorJob($0), after: .seconds(3600), clock: ContinuousClock()) },
                { polling.enqueue(ExecutorJob($0), at: .now.advanced(by: .seconds(3600)), clock: ContinuousClock()) }
            )
            #expect(single == [true, true, true])
        }
    #endif

    #if !(os(macOS) || os(iOS) || os(tvOS) || os(watchOS) || os(visionOS))
        @Test(.bug("https://github.com/rule-codes/Issues/issues/428"))
        func `a job, a job after a delay and a job at an instant are one hop each on Main.shared`() async {
            await Thread.Executor.Test.Turn.exit.take()
            defer { Thread.Executor.Test.Turn.exit.give() }

            await #expect(processExitsWith: .success) {
                let main = Thread.Executor.Main.shared
                let single = await `Thread.Executor.Hops Tests`.areSingle(
                    main.hops,
                    shutdown: { main.shutdown() },
                    enqueues: { main.enqueue(ExecutorJob($0)) },
                    { main.enqueue(ExecutorJob($0), after: .seconds(3600), clock: ContinuousClock()) },
                    { main.enqueue(ExecutorJob($0), at: .now.advanced(by: .seconds(3600)), clock: ContinuousClock()) }
                )
                precondition(single == [true, true, true], "one hop each: \(single)")
            }
        }
    #endif
}
