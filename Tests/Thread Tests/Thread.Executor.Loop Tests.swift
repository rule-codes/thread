import Executor
import Kernel_Completion
import Kernel_Event
import Kernel_Test_Support
import Kernel_Thread
import Stack_Atomic
import Standard_Library_Extensions_Test_Support
import Synchronizer
import Testing

@testable import Thread

@Suite(.hang)
struct `Thread.Executor.Loop Tests` {

    private static func runs(
        from inbox: borrowing Executor::Executor.Job.Inbox,
        _ schedule: @escaping @Sendable (UnownedJob) -> Bool
    ) -> Task<Int, Never>? {
        let hand = Thread.Executor.Test.Hand { #expect(schedule($0)) }
        let task = Task(executorPreference: hand) { 42 }
        var jobs = inbox.take()
        guard let link = jobs.next() else { return nil }
        unsafe link.job.runSynchronously(on: hand.asUnownedTaskExecutor())
        return task
    }

    private static func wakes<Source: _Concurrency.Clock<Duration>>(
        _ sleeper: Synchronizer.Blocking<1>,
        measuring clock: Source,
        _ wake: @escaping @Sendable () -> Void
    ) async {
        let hasWoken = Kernel.Thread.Test.Box(false)
        let other = Thread.Executor()
        let waker = sleeper.synchronize {
            let waker = Task(executorPreference: other) {
                wake()
                hasWoken.withLock { $0 = true }
            }
            let deadline = clock.now.advanced(by: .milliseconds(100))
            while !hasWoken.withLock({ $0 }) && clock.now < deadline { Kernel.Thread.yield() }
            #expect(!hasWoken.withLock { $0 })
            #expect(sleeper.wait(condition: 0, timeout: .seconds(10)))
            return waker
        }
        await waker.value
        other.shutdown()
    }

    @Test(.bug("https://github.com/rule-codes/Issues/issues/428"))
    func `a wake of an inbox waits for a loop on its way to sleep, and then wakes it`() async {
        let loop = Thread.Executor.Loop(mode: .serial, followsOverride: false)
        await Self.wakes(loop.inbox.wait, measuring: ContinuousClock()) { loop.inbox.wake() }
    }

    @Test(.bug("https://github.com/rule-codes/Issues/issues/428"))
    func `Completion takes a timed job among the jobs without a time once it takes no more timed ones`() async throws {
        let loop = Thread.Executor.Completion.Loop(kernel: Thread.Executor.Completion.Test.syntheticKernel())
        let isClosed = loop.timed.close()
        #expect(isClosed)
        let task = Self.runs(from: loop.inbox) { job in
            loop.schedule(job, at: .init(after: .seconds(3600), clock: ContinuousClock()), tolerance: .zero)
        }
        let value = try await #require(task).value
        #expect(value == 42)
    }

    @Test(.bug("https://github.com/rule-codes/Issues/issues/428"))
    func `a timed job sent from the thread of one Completion runs on the thread of the other`() async {
        let sender = Thread.Executor.Completion(kernel: Thread.Executor.Completion.Test.syntheticKernel()) { _ in .continue }
        let receiver = Thread.Executor.Completion(kernel: Thread.Executor.Completion.Test.syntheticKernel()) { _ in .continue }
        let hand = Thread.Executor.Test.Hand { job in
            receiver.enqueue(ExecutorJob(job), after: .zero, clock: ContinuousClock())
        }
        let sent = await Task(executorPreference: sender) {
            Task(executorPreference: hand) { receiver.isIsolatingCurrentContext() }
        }.value
        #expect(await sent.value == true)
        sender.shutdown()
        receiver.shutdown()
    }

    #if !os(Windows)
        private static func counted(_ wakes: Kernel.Thread.Test.Box<Int>) -> Thread.Executor.Completion.Loop {
            let driver = Kernel.Completion.Driver(
                submit: { _, _ in },
                flush: { .zero },
                drain: { _ in .zero },
                wait: { _, _ in .wakeup },
                close: {}
            )
            return Thread.Executor.Completion.Loop(
                kernel: Kernel.Completion(
                    driver: driver,
                    wakeup: Kernel.Wakeup.Channel(signal: { wakes.withLock { $0 += 1 } }),
                    notification: nil,
                    capabilities: .init()
                )
            )
        }

        @Test
        func `a job wakes a Completion that waits, and the next one leaves it to that wake`() async {
            let wakes = Kernel.Thread.Test.Box(0)
            let loop = Self.counted(wakes)
            let hand = Thread.Executor.Test.Hand { job in
                #expect(loop.push(job))
            }
            let isParked = loop.inbox.park()
            #expect(isParked)
            let tasks = [Task(executorPreference: hand) { 1 }, Task(executorPreference: hand) { 2 }]
            #expect(wakes.withLock { $0 } == 1)

            var links = loop.inbox.take()
            while let link = links.next() {
                unsafe link.job.runSynchronously(on: hand.asUnownedTaskExecutor())
            }
            #expect(await tasks[0].value + tasks[1].value == 3)
        }

        @Test(.bug("https://github.com/rule-codes/Issues/issues/428"))
        func `a timed job wakes a Completion that waits, and the next one leaves it to that wake`() async {
            let wakes = Kernel.Thread.Test.Box(0)
            let loop = Self.counted(wakes)
            let hand = Thread.Executor.Test.Hand { job in
                #expect(loop.schedule(job, at: .init(after: .zero, clock: ContinuousClock()), tolerance: .zero))
            }
            let isParked = loop.timed.park()
            #expect(isParked)
            let tasks = [Task(executorPreference: hand) { 1 }, Task(executorPreference: hand) { 2 }]
            #expect(wakes.withLock { $0 } == 1)

            var links = loop.timed.take()
            while let link = links.next() {
                unsafe link.take().job.runSynchronously(on: hand.asUnownedTaskExecutor())
            }
            #expect(await tasks[0].value + tasks[1].value == 3)
        }

        @Test(.bug("https://github.com/rule-codes/Issues/issues/428"))
        func `Polling takes a timed job among the jobs without a time once it takes no more timed ones`() async throws {
            let loop = Thread.Executor.Polling.Loop(source: Thread.Executor.Polling.Test.syntheticSource(), followsOverride: false)
            let isClosed = loop.timed.close()
            #expect(isClosed)
            let task = Self.runs(from: loop.inbox) { job in
                loop.schedule(job, at: .init(after: .seconds(3600), clock: ContinuousClock()), tolerance: .zero)
            }
            let value = try await #require(task).value
            #expect(value == 42)
        }

        @Test(.bug("https://github.com/rule-codes/Issues/issues/428"))
        func `a wake of Polling waits for a loop on its way to sleep, and then wakes it`() async {
            let loop = Thread.Executor.Polling.Loop(source: Thread.Executor.Polling.Test.syntheticSource(), followsOverride: false)
            await Self.wakes(loop.idle, measuring: ContinuousClock()) { loop.wake() }
        }

        @Test(.bug("https://github.com/rule-codes/Issues/issues/428"))
        func `a timed job sent from the thread of one Polling runs on the thread of the other`() async {
            let sender = Thread.Executor.Polling(source: Thread.Executor.Polling.Test.syntheticSource()) { _ in .continue }
            let receiver = Thread.Executor.Polling(source: Thread.Executor.Polling.Test.syntheticSource()) { _ in .continue }
            let hand = Thread.Executor.Test.Hand { job in
                receiver.enqueue(ExecutorJob(job), after: .zero, clock: ContinuousClock())
            }
            let sent = await Task(executorPreference: sender) {
                Task(executorPreference: hand) { receiver.isIsolatingCurrentContext() }
            }.value
            #expect(await sent.value == true)
            sender.shutdown()
            receiver.shutdown()
        }

        @Test
        func `a loop follows a job's priority only where its executor tracks overrides`() {
            for (override, follows) in [(Thread.Executor.Override.tracked, true), (.ignored, false)] {
                let executor = Thread.Executor(override: override)
                #expect(executor.loop.followsOverride == follows)
                executor.shutdown()
                let polling = Thread.Executor.Polling(
                    source: Thread.Executor.Polling.Test.syntheticSource(),
                    override: override
                ) { _ in .continue }
                #expect(polling.loop.followsOverride == follows)
                polling.shutdown()
            }
        }
    #endif
}
