import Dispatch
import Kernel_Event
import Kernel_Test_Support
import Kernel_Thread
import Standard_Library_Extensions_Test_Support
import Synchronization
import Testing

@testable import Thread

#if !os(Windows)

    extension Thread.Executor.Polling {
        enum Test {}
    }

    @Suite
    struct `Thread.Executor.Polling Tests` {}

    extension Thread.Executor.Polling.Test {

        static func syntheticSource() -> Kernel.Event.Source {
            let wakes = Kernel.Thread.Test.Harness(0)
            let consumed = Kernel.Thread.Test.Box<Int>(0)
            let driver = Kernel.Event.Driver(
                add: { _, _, _, _ in },
                modify: { _, _, _, _, _ in },
                remove: { _, _, _ in },
                arm: { _, _, _ in },
                poll: { deadline, _ in
                    guard deadline == nil else { return 0 }
                    let target = consumed.withLock { $0 } + 1

                    do {
                        try wakes.wait(until: { $0 >= target }, timeout: .seconds(1))
                        consumed.withLock { $0 = target }
                    } catch {}
                    return 0
                },
                close: {}
            )
            return Kernel.Event.Source(
                driver: driver,
                wakeup: Kernel.Wakeup.Channel(signal: { wakes.update { $0 += 1 } })
            )
        }
    }

    extension `Thread.Executor.Polling Tests` {
        @Test
        func `Polling.Outcome enum exists`() {
            _ = Thread.Executor.Polling.Outcome.continue
            _ = Thread.Executor.Polling.Outcome.halt
        }

        @Test
        func `construct and shutdown with synthetic source completes`() {
            let executor = Thread.Executor.Polling(
                source: Thread.Executor.Polling.Test.syntheticSource()
            ) { _ in .continue }
            executor.shutdown()

        }
    }

    extension `Thread.Executor.Polling Tests` {
        @Test(.hang)
        func `construct and shutdown with the platform source completes`() throws {
            let executor = Thread.Executor.Polling(source: try Kernel.Event.Source.platform()) { _ in .continue }
            executor.shutdown()
            executor.shutdown()
        }

        @Test(.hang)
        func `a task on the platform source runs and gives its value`() async throws {
            let executor = Thread.Executor.Polling(source: try Kernel.Event.Source.platform()) { _ in .continue }
            let value = await Task(executorPreference: executor) { 42 }.value
            #expect(value == 42)
            executor.shutdown()
        }
    }

    extension `Thread.Executor.Polling Tests` {

        @Test(.hang, .bug("https://github.com/rule-codes/Issues/issues/428"))
        func `enqueue during shutdown drain never overlaps a still-draining job`() async throws {
            struct State {
                var job1Running = false
                var releaseJob1 = false
            }
            let harness = Kernel.Thread.Test.Harness(State())
            let executor = Thread.Executor.Polling(
                source: Thread.Executor.Polling.Test.syntheticSource()
            ) { _ in .continue }
            let activeJobs = Kernel.Thread.Test.Box<Int>(0)
            let concurrentExecutionDetected = Kernel.Thread.Test.Box<Bool>(false)

            Task(executorPreference: executor) {
                activeJobs.withLock { $0 += 1 }
                harness.update { $0.job1Running = true }
                do { try harness.wait(until: { $0.releaseJob1 }, timeout: .seconds(10)) } catch {}
                activeJobs.withLock { $0 -= 1 }
            }

            try harness.wait(until: { $0.job1Running }, timeout: .seconds(10))

            let shutdownThread = try Kernel.Thread.spawn {
                executor.shutdown()
            }

            await Thread.Executor.Test.Order.until(polling: ContinuousClock()) { executor.runtime == .draining }

            Task(executorPreference: executor) {
                let depth = activeJobs.withLock {
                    $0 += 1
                    return $0
                }
                if depth > 1 {
                    concurrentExecutionDetected.withLock { $0 = true }
                }
                activeJobs.withLock { $0 -= 1 }
            }

            let overlapObserved = concurrentExecutionDetected.withLock { $0 }

            harness.update { $0.releaseJob1 = true }

            do throws(Kernel.Thread.Error) {
                try shutdownThread.join()
            } catch {
            }

            #expect(overlapObserved == false)
        }
    }

    extension `Thread.Executor.Polling Tests` {
        @Test(.hang)
        func `each polling executor's thread lives while it is held and ends when its last reference goes, without shutdown`() async {
            let ended = Thread.Executor.Test.Ended()
            var held = (0..<50).map { _ in
                Thread.Executor.Polling(source: Thread.Executor.Polling.Test.syntheticSource()) { _ in .continue }
            }
            for executor in held {
                #expect(await Thread.Executor.Test.Ending.plant(on: executor, ended))
            }
            #expect(Thread.Executor.Test.Ending.count(ended, 1, within: .zero) == 0)
            held.removeAll()
            #expect(Thread.Executor.Test.Ending.count(ended, 50, within: .seconds(10)) == 50)
        }
    }

    extension Thread.Executor.Polling.Test {

        fileprivate static func scriptedSource() -> Kernel.Event.Source {
            let wakes = Kernel.Thread.Test.Harness(0)
            let consumed = Kernel.Thread.Test.Box<Int>(0)
            let polls = Kernel.Thread.Test.Box<Int>(0)
            let driver = Kernel.Event.Driver(
                add: { _, _, _, _ in },
                modify: { _, _, _, _, _ in },
                remove: { _, _, _ in },
                arm: { _, _, _ in },
                poll: { _, _ throws(Kernel.Event.Driver.Error) -> Int in
                    let poll = polls.withLock {
                        $0 += 1
                        return $0
                    }
                    if poll == 1 { throw .notRegistered }
                    if poll == 2 { return 0 }
                    let target = consumed.withLock { $0 } + 1
                    do {
                        try wakes.wait(until: { $0 >= target }, timeout: .seconds(1))
                        consumed.withLock { $0 = target }
                    } catch {}
                    return 0
                },
                close: {}
            )
            return Kernel.Event.Source(
                driver: driver,
                wakeup: Kernel.Wakeup.Channel(signal: { wakes.update { $0 += 1 } })
            )
        }
    }

    extension `Thread.Executor.Polling Tests` {
        @Test(.hang)
        func `isolation holds on the executor's thread only, and is unknown after shutdown`() async {
            let executor = Thread.Executor.Polling(
                source: Thread.Executor.Polling.Test.syntheticSource()
            ) { _ in .continue }
            #expect(executor.isIsolatingCurrentContext() == false)
            let inside = await Task(executorPreference: executor) { () -> Bool? in
                executor.checkIsolated()
                return executor.isIsolatingCurrentContext()
            }.value
            #expect(inside == true)
            executor.shutdown()
            #expect(executor.isIsolatingCurrentContext() == nil)
        }

        @Test
        func `checkIsolated off the executor's thread traps`() async {
            await Thread.Executor.Test.Turn.exit.take()
            defer { Thread.Executor.Test.Turn.exit.give() }

            await #expect(processExitsWith: .failure) {
                let executor = Thread.Executor.Polling(
                    source: Thread.Executor.Polling.Test.syntheticSource()
                ) { _ in .continue }
                executor.checkIsolated()
            }
        }

        @Test(.hang)
        func `a job on the executor reaches its source, and no other code does`() async {
            let executor = Thread.Executor.Polling(
                source: Thread.Executor.Polling.Test.syntheticSource()
            ) { _ in .continue }
            let count = { @Sendable in
                executor.source { source in
                    source.wakeup.wake()
                    return 1
                }
            }
            let inside = await Task(executorPreference: executor) { count() }.value
            #expect(inside == 1)
            #expect(count() == nil)
            executor.shutdown()
            #expect(count() == nil)
        }

        @Test(.hang)
        func `an executor that may take any number of events a poll runs its jobs`() async {
            let executor = Thread.Executor.Polling(
                source: Thread.Executor.Polling.Test.syntheticSource(),
                maxEventsPerPoll: .max
            ) { _ in .continue }
            #expect(await Task(executorPreference: executor) { 42 }.value == 42)
            executor.shutdown()
        }

        @Test
        func `a job enqueued after shutdown traps and names the executor`() async {
            await Thread.Executor.Test.Turn.exit.take()
            defer { Thread.Executor.Test.Turn.exit.give() }

            let result = await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
                let executor = Thread.Executor.Polling(
                    source: Thread.Executor.Polling.Test.syntheticSource()
                ) { _ in .continue }
                executor.shutdown()
                _ = await Task(executorPreference: executor) { 42 }.value
            }
            if _isDebugAssertConfiguration() {
                let message = result.map { Swift.String(decoding: $0.standardErrorContent, as: UTF8.self) } ?? ""
                #expect(message.contains("Thread.Executor.Polling.enqueue(_:) after shutdown() closed its inbox"))
            }
        }

        @Test(.hang)
        func `tick receives the poll error from its events, then the events of later polls`() throws {
            struct Seen {
                var failure: Kernel.Event.Driver.Error?
                var counts: [Int] = []
            }
            let seen = Kernel.Thread.Test.Harness(Seen())
            let executor = Thread.Executor.Polling(
                source: Thread.Executor.Polling.Test.scriptedSource()
            ) { events in
                do throws(Kernel.Event.Driver.Error) {
                    try events { span in
                        let count = span.count
                        seen.update { $0.counts.append(count) }
                    }
                } catch {
                    seen.update { $0.failure = error }
                }
                return .continue
            }
            try seen.wait(until: { $0.failure != nil && !$0.counts.isEmpty }, timeout: .seconds(10))
            executor.shutdown()
            let result = seen.withLock { $0 }
            #expect(result.failure == .notRegistered)
            #expect(result.counts.allSatisfy { $0 == 0 })
        }

        @Test(.hang, .bug("https://github.com/rule-codes/Issues/issues/428"))
        func `halt from tick ends the loop without a shutdown`() async throws {
            let ticked = Kernel.Thread.Test.Harness(false)
            let executor = Thread.Executor.Polling(
                source: Thread.Executor.Polling.Test.scriptedSource()
            ) { _ in
                ticked.update { $0 = true }
                return .halt
            }
            try ticked.wait(until: { $0 }, timeout: .seconds(10))
            await Thread.Executor.Test.Order.until(polling: ContinuousClock()) { executor.runtime == .terminated }
            #expect(executor.runtime == .terminated)
            executor.shutdown()
        }

        @Test(.hang)
        func `rest from tick stops the polling, and jobs still run until shutdown`() async throws {
            let ticks = Kernel.Thread.Test.Harness(0)
            let executor = Thread.Executor.Polling(
                source: Thread.Executor.Polling.Test.scriptedSource()
            ) { _ in
                ticks.update { $0 += 1 }
                return .rest
            }
            try ticks.wait(until: { $0 == 1 }, timeout: .seconds(10))
            for value in 0..<100 {
                let ran = await Task(executorPreference: executor) { value }.value
                #expect(ran == value)
            }
            #expect(executor.runtime == .running)
            #expect(ticks.withLock { $0 } == 1)
            executor.shutdown()
            #expect(executor.runtime == .terminated)
        }

        @Test(.hang, .bug("https://github.com/rule-codes/Issues/issues/428"))
        func `a timed job runs at its instant on an executor at rest, whose source is polled no more`() async throws {
            let ticks = Kernel.Thread.Test.Harness(0)
            let executor = Thread.Executor.Polling(
                source: Thread.Executor.Polling.Test.scriptedSource()
            ) { _ in
                ticks.update { $0 += 1 }
                return .rest
            }
            try ticks.wait(until: { $0 == 1 }, timeout: .seconds(10))
            let ran = await Thread.Executor.Test.Timed.run(on: executor, measuring: ContinuousClock()) { job, delay, tolerance in
                executor.enqueue(ExecutorJob(job), after: delay, tolerance: tolerance, clock: ContinuousClock())
            }
            #expect(Thread.Executor.Test.Timed.onTime(ran), "ran at \(ran)")
            #expect(executor.timed.wakes == 1)
            #expect(ticks.withLock { $0 } == 1)
            executor.shutdown()
        }

        @Test(.hang)
        func `a source that refuses to end a registration leaves the executor running`() async throws {
            let removed = Kernel.Thread.Test.Box(0)
            let source = Kernel.Event.Source(
                driver: Kernel.Event.Driver(
                    add: { _, _, _, _ in },
                    modify: { _, _, _, _, _ in },
                    remove: { _, _, _ throws(Kernel.Event.Driver.Error) in
                        removed.withLock { $0 += 1 }
                        throw .notRegistered
                    },
                    arm: { _, _, _ in },
                    poll: { _, _ in 0 },
                    close: {}
                ),
                wakeup: Kernel.Wakeup.Channel(signal: {})
            )
            let executor = Thread.Executor.Polling(source: source) { _ in .continue }
            let id = try await Task(executorPreference: executor) {
                try executor.source { source throws(Kernel.Event.Driver.Error) in
                    try source.register(lent: .invalid, interest: .read)
                }
            }.value
            executor.loop.deregister(try #require(id), lent: .invalid)
            #expect(removed.withLock { $0 } == 1)
            #expect(await Task(executorPreference: executor) { 42 }.value == 42)
            executor.shutdown()
        }
    }

    extension `Thread.Executor.Polling Tests` {
        @Test(.hang)
        func `each job runs once under many producers`() async {
            let executor = Thread.Executor.Polling(
                source: Thread.Executor.Polling.Test.syntheticSource()
            ) { _ in .continue }
            let producers = 8
            let perProducer = 500
            // SAFETY: a Mutex, not an actor: it guards only short appends and reads of this record, none across an await; no atomic holds a collection.
            let runs = Mutex([Int](repeating: 0, count: producers * perProducer))
            await withTaskGroup(of: Void.self) { group in
                for producer in 0..<producers {
                    group.addTask {
                        var tasks: [Task<Void, Never>] = []
                        for index in 0..<perProducer {
                            let slot = producer * perProducer + index
                            tasks.append(
                                Task(executorPreference: executor) {
                                    runs.withLock { $0[slot] += 1 }
                                }
                            )
                        }
                        for task in tasks { await task.value }
                    }
                }
            }
            let counts = runs.withLock { $0 }
            #expect(counts.allSatisfy { $0 == 1 })
            executor.shutdown()
        }
    }
    extension `Thread.Executor.Polling Tests` {

        @Test(.hang)
        func `high jobs run before an earlier low job, which runs within the fairness bound`() async {
            let executor = Thread.Executor.Polling(
                source: Thread.Executor.Polling.Test.syntheticSource()
            ) { _ in .continue }
            let order = Thread.Executor.Test.Order()
            let hold = await order.hold(executor)
            let tasks = await order.enqueue(high: 40, on: executor)
            order.release()
            await order.changes.until { order.ran.count == 41 }
            #expect(order.isFair)
            await hold.value
            for task in tasks { await task.value }
            executor.shutdown()
        }
    }

#endif

#if !os(Windows)

    extension `Thread.Executor.Polling Tests` {

        @Test(.hang)
        func `a job reads the name and has the stack its executor was given`() async {
            let executor = Thread.Executor.Polling(
                source: Thread.Executor.Polling.Test.syntheticSource(),
                thread: .init(name: "ledger", stack: .init(size: 67_108_864))
            ) { _ in .continue }
            let (name, depth) = await Task(executorPreference: executor) {
                (Kernel.Thread.Test.name(), Thread.Executor.Test.Descent.descend(32 << 20))
            }.value
            #expect(name == "ledger")
            #expect(depth > 0)
            executor.shutdown()
        }

        @Test(.hang)
        func `an executor made without options names its thread polling`() async {
            let executor = Thread.Executor.Polling(
                source: Thread.Executor.Polling.Test.syntheticSource()
            ) { _ in .continue }
            let name = await Task(executorPreference: executor) { Kernel.Thread.Test.name() }.value
            #expect(name == "polling")
            executor.shutdown()
        }
    }

#endif
