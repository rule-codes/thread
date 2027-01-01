import Dispatch
import Kernel_Completion
import Kernel_Event
import Kernel_Test_Support
import Kernel_Thread
import Standard_Library_Extensions_Test_Support
import Synchronization
import Testing

@testable import Thread

extension Thread.Executor.Completion {
    enum Test {}
}

@Suite
struct `Thread.Executor.Completion Tests` {}

#if os(Windows)
    extension Thread.Executor.Completion.Test {

        static func syntheticKernel() -> Kernel.Completion {
            do throws(Kernel.Completion.Error) {
                return try Kernel.Completion.platform()
            } catch {
                preconditionFailure("a completion port opens: \(error)")
            }
        }

        static func timedKernel() -> Kernel.Completion { syntheticKernel() }
    }
#else
    extension Thread.Executor.Completion.Test {

        static func syntheticKernel() -> Kernel.Completion {
            let wakes = Kernel.Thread.Test.Harness(0)
            let consumed = Kernel.Thread.Test.Box<Int>(0)
            let driver = Kernel.Completion.Driver(
                submit: { _, _ in },
                flush: { .zero },
                drain: { _ in .zero },
                wait: { _, _ in
                    let target = consumed.withLock { $0 } + 1
                    do {
                        try wakes.wait(until: { $0 >= target }, timeout: .seconds(1))
                        consumed.withLock { $0 = target }
                    } catch {}
                    return .wakeup
                },
                close: {}
            )
            return Kernel.Completion(
                driver: driver,
                wakeup: Kernel.Wakeup.Channel(signal: { wakes.update { $0 += 1 } }),
                notification: nil,
                capabilities: .init()
            )
        }
    }

    extension Thread.Executor.Completion.Test {

        static func timedKernel() -> Kernel.Completion {
            let wakes = Kernel.Thread.Test.Harness(0)
            let consumed = Kernel.Thread.Test.Box<Int>(0)
            let driver = Kernel.Completion.Driver(
                submit: { _, _ in },
                flush: { .zero },
                drain: { _ in .zero },
                wait: { deadline, _ in
                    let target = consumed.withLock { $0 } + 1
                    let left = deadline.remaining(at: Clock.Continuous.now) ?? .seconds(1)
                    do {
                        try wakes.wait(until: { $0 >= target }, timeout: left)
                        consumed.withLock { $0 = target }
                        return .wakeup
                    } catch {
                        return .deadline
                    }
                },
                close: {}
            )
            return Kernel.Completion(
                driver: driver,
                wakeup: Kernel.Wakeup.Channel(signal: { wakes.update { $0 += 1 } }),
                notification: nil,
                capabilities: .init()
            )
        }
    }
#endif

extension `Thread.Executor.Completion Tests` {
    @Test
    func `construct and shutdown with synthetic kernel completes`() {
        let executor = Thread.Executor.Completion(
            kernel: Thread.Executor.Completion.Test.syntheticKernel()
        ) { _ in .continue }
        executor.shutdown()

    }
}

extension `Thread.Executor.Completion Tests` {

    @Test(.hang, .bug("https://github.com/rule-codes/Issues/issues/428"))
    func `enqueue during shutdown drain never overlaps a still-draining job`() async throws {
        struct State {
            var job1Running = false
            var releaseJob1 = false
        }
        let harness = Kernel.Thread.Test.Harness(State())
        let executor = Thread.Executor.Completion(
            kernel: Thread.Executor.Completion.Test.syntheticKernel()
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

#if !os(Windows)
    extension `Thread.Executor.Completion Tests` {
        @Test(.hang)
        func `each completion executor's thread lives while it is held and ends when its last reference goes, without shutdown`() async {
            let ended = Thread.Executor.Test.Ended()
            var held = (0..<50).map { _ in
                Thread.Executor.Completion(kernel: Thread.Executor.Completion.Test.syntheticKernel()) { _ in .continue }
            }
            for executor in held {
                #expect(await Thread.Executor.Test.Ending.plant(on: executor, ended))
            }
            #expect(Thread.Executor.Test.Ending.count(ended, 1, within: .zero) == 0)
            held.removeAll()
            #expect(Thread.Executor.Test.Ending.count(ended, 50, within: .seconds(10)) == 50)
        }
    }
#endif

#if !os(Windows)
    extension Thread.Executor.Completion.Test {

        fileprivate static func scriptedKernel(failFirstWait: Bool) -> Kernel.Completion {
            let wakes = Kernel.Thread.Test.Harness(0)
            let consumed = Kernel.Thread.Test.Box<Int>(0)
            let waits = Kernel.Thread.Test.Box<Int>(0)
            let driver = Kernel.Completion.Driver(
                submit: { _, _ in },
                flush: { .zero },
                drain: { _ in .zero },
                wait: { _, visitor throws(Kernel.Completion.Error) -> Kernel.Completion.Wait.End in
                    let wait = waits.withLock {
                        $0 += 1
                        return $0
                    }
                    switch wait {
                    case 1:
                        if failFirstWait { throw .submissionQueueFull }
                        return []

                    case 2:
                        visitor(Kernel.Completion.Event(token: 2, result: .init(rawValue: 0)))
                        return .completions

                    case 3:
                        visitor(Kernel.Completion.Event(token: 3, result: .init(rawValue: 0)))
                        return .completions

                    default:
                        let target = consumed.withLock { $0 } + 1
                        do {
                            try wakes.wait(until: { $0 >= target }, timeout: .seconds(1))
                            consumed.withLock { $0 = target }
                        } catch {}
                        return .wakeup
                    }
                },
                close: {}
            )
            return Kernel.Completion(
                driver: driver,
                wakeup: Kernel.Wakeup.Channel(signal: { wakes.update { $0 += 1 } }),
                notification: nil,
                capabilities: .init()
            )
        }
    }
#endif

extension `Thread.Executor.Completion Tests` {
    @Test(.hang)
    func `isolation holds on the executor's thread only, and is unknown after shutdown`() async {
        let executor = Thread.Executor.Completion(
            kernel: Thread.Executor.Completion.Test.syntheticKernel()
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
            let executor = Thread.Executor.Completion(
                kernel: Thread.Executor.Completion.Test.syntheticKernel()
            ) { _ in .continue }
            executor.checkIsolated()
        }
    }

    #if !os(Windows)
        @Test(.hang)
        func `a job on the executor reaches its kernel, and no other code does`() async {
            let executor = Thread.Executor.Completion(
                kernel: Thread.Executor.Completion.Test.syntheticKernel()
            ) { _ in .continue }
            let inside = await Task(executorPreference: executor) {
                executor.kernel { $0.overflowCount }
            }.value
            #expect(inside == .zero)
            #expect(executor.kernel { $0.overflowCount } == nil)
            executor.shutdown()
            #expect(executor.kernel { $0.overflowCount } == nil)
        }
    #endif

    @Test(.hang)
    func `an executor that may take any number of completions a poll runs its jobs`() async {
        let executor = Thread.Executor.Completion(
            kernel: Thread.Executor.Completion.Test.syntheticKernel(),
            maxCompletionsPerPoll: .max
        ) { _ in .continue }
        #expect(await Task(executorPreference: executor) { 42 }.value == 42)
        executor.shutdown()
    }

    @Test
    func `a job enqueued after shutdown traps and names the executor`() async {
        await Thread.Executor.Test.Turn.exit.take()
        defer { Thread.Executor.Test.Turn.exit.give() }

        let result = await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            let executor = Thread.Executor.Completion(
                kernel: Thread.Executor.Completion.Test.syntheticKernel()
            ) { _ in .continue }
            executor.shutdown()
            _ = await Task(executorPreference: executor) { 42 }.value
        }
        if _isDebugAssertConfiguration() {
            let message = result.map { Swift.String(decoding: $0.standardErrorContent, as: UTF8.self) } ?? ""
            #expect(message.contains("Thread.Executor.Completion.enqueue(_:) after shutdown() closed its inbox"))
        }
    }

    #if !os(Windows)
        @Test(.hang)
        func `tick hands the events of each wait to its body`() throws {
            let seen = Kernel.Thread.Test.Harness([Kernel.Completion.Token]())
            let executor = Thread.Executor.Completion(
                kernel: Thread.Executor.Completion.Test.scriptedKernel(failFirstWait: false)
            ) { events in
                var tokens: [Kernel.Completion.Token] = []
                do {
                    try events { span in
                        for index in span.indices { tokens.append(span[index].token) }
                    }
                } catch {}
                seen.update { $0 += tokens }
                return .continue
            }
            try seen.wait(until: { $0.count >= 2 }, timeout: .seconds(10))
            executor.shutdown()
            #expect(seen.withLock { $0 } == [2, 3])
        }

        @Test(.hang, .bug("https://github.com/rule-codes/Issues/issues/428"))
        func `tick receives the wait error from its events, and halt ends the loop`() async throws {
            let failure = Kernel.Thread.Test.Harness<Kernel.Completion.Error?>(nil)
            let executor = Thread.Executor.Completion(
                kernel: Thread.Executor.Completion.Test.scriptedKernel(failFirstWait: true)
            ) { events in
                do throws(Kernel.Completion.Error) {
                    try events { _ in }
                    return .continue
                } catch {
                    failure.update { $0 = error }
                    return .halt
                }
            }
            try failure.wait(until: { $0 != nil }, timeout: .seconds(10))
            #expect(failure.withLock { $0 } == .submissionQueueFull)
            await Thread.Executor.Test.Order.until(polling: ContinuousClock()) { executor.runtime == .terminated }
            #expect(executor.runtime == .terminated)
            executor.shutdown()
        }
    #endif
}

extension `Thread.Executor.Completion Tests` {
    @Test(.hang)
    func `each job runs once under many producers`() async {
        let executor = Thread.Executor.Completion(
            kernel: Thread.Executor.Completion.Test.syntheticKernel()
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
extension `Thread.Executor.Completion Tests` {

    @Test(.hang)
    func `high jobs run before an earlier low job, which runs within the fairness bound`() async {
        let executor = Thread.Executor.Completion(
            kernel: Thread.Executor.Completion.Test.syntheticKernel()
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

#if !os(Windows)

    extension `Thread.Executor.Completion Tests` {

        @Test(.hang)
        func `a job reads the name and has the stack its executor was given`() async {
            let executor = Thread.Executor.Completion(
                kernel: Thread.Executor.Completion.Test.syntheticKernel(),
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
        func `an executor made without options names its thread completion`() async {
            let executor = Thread.Executor.Completion(
                kernel: Thread.Executor.Completion.Test.syntheticKernel()
            ) { _ in .continue }
            let name = await Task(executorPreference: executor) { Kernel.Thread.Test.name() }.value
            #expect(name == "completion")
            executor.shutdown()
        }
    }

#endif
