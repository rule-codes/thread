import Dispatch
import Kernel_Test_Support
import Synchronization
import Testing

@testable import Thread

#if !os(Windows)

    extension Thread.Executor.Completion {
        enum Test {
            @Suite struct Unit {}
            @Suite struct `Edge Case` {}
        }
    }

    extension Thread.Executor.Completion.Test {

        static func syntheticKernel() -> POSIX.Kernel.Completion {
            let wakes = POSIX.Kernel.Thread.Test.Harness(0)
            let consumed = POSIX.Kernel.Thread.Test.Box<Int>(0)
            let driver = POSIX.Kernel.Completion.Driver(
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
            return POSIX.Kernel.Completion(
                driver: driver,
                wakeup: POSIX.Kernel.Wakeup.Channel(signal: { wakes.update { $0 += 1 } }),
                notification: nil,
                capabilities: .init()
            )
        }
    }

    extension Thread.Executor.Completion.Test {

        static func timedKernel() -> POSIX.Kernel.Completion {
            let wakes = POSIX.Kernel.Thread.Test.Harness(0)
            let consumed = POSIX.Kernel.Thread.Test.Box<Int>(0)
            let driver = POSIX.Kernel.Completion.Driver(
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
            return POSIX.Kernel.Completion(
                driver: driver,
                wakeup: POSIX.Kernel.Wakeup.Channel(signal: { wakes.update { $0 += 1 } }),
                notification: nil,
                capabilities: .init()
            )
        }
    }

    extension Thread.Executor.Completion.Test.Unit {
        @Test
        func `construct and shutdown with synthetic kernel completes`() {
            let executor = Thread.Executor.Completion(
                kernel: Thread.Executor.Completion.Test.syntheticKernel()
            ) { _ in .continue }
            executor.shutdown()

        }
    }

    extension Thread.Executor.Completion.Test.`Edge Case` {

        @Test
        func `enqueue during shutdown drain never overlaps a still-draining job`() async throws {
            struct State {
                var job1Running = false
                var releaseJob1 = false
            }
            let harness = POSIX.Kernel.Thread.Test.Harness(State())
            let executor = Thread.Executor.Completion(
                kernel: Thread.Executor.Completion.Test.syntheticKernel()
            ) { _ in .continue }
            let activeJobs = POSIX.Kernel.Thread.Test.Box<Int>(0)
            let concurrentExecutionDetected = POSIX.Kernel.Thread.Test.Box<Bool>(false)

            Task(executorPreference: executor) {
                activeJobs.withLock { $0 += 1 }
                harness.update { $0.job1Running = true }
                do { try harness.wait(until: { $0.releaseJob1 }, timeout: .seconds(10)) } catch {}
                activeJobs.withLock { $0 -= 1 }
            }

            try harness.wait(until: { $0.job1Running }, timeout: .seconds(10))

            let shutdownThread = try POSIX.Kernel.Thread.spawn {
                executor.shutdown()
            }

            try await Task.sleep(for: .milliseconds(100))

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

            do throws(POSIX.Kernel.Thread.Error) {
                try shutdownThread.join()
            } catch {
            }

            #expect(overlapObserved == false)
        }
    }

    extension Thread.Executor.Completion.Test.Unit {
        @Test
        func `each completion executor's thread lives while it is held and ends when its last reference goes, without shutdown`() async {
            let ended = DispatchSemaphore(value: 0)
            var held = (0..<50).map { _ in
                Thread.Executor.Completion(kernel: Thread.Executor.Completion.Test.syntheticKernel()) { _ in .continue }
            }
            for executor in held {
                #expect(await Thread.Executor.Test.Ending.plant(on: executor, ended))
            }
            #expect(Thread.Executor.Test.Ending.count(ended, 1, within: 0) == 0)
            held.removeAll()
            #expect(Thread.Executor.Test.Ending.count(ended, 50, within: 10) == 50)
        }
    }

    extension Thread.Executor.Completion.Test {

        fileprivate static func scriptedKernel(failFirstWait: Bool) -> POSIX.Kernel.Completion {
            let wakes = POSIX.Kernel.Thread.Test.Harness(0)
            let consumed = POSIX.Kernel.Thread.Test.Box<Int>(0)
            let waits = POSIX.Kernel.Thread.Test.Box<Int>(0)
            let driver = POSIX.Kernel.Completion.Driver(
                submit: { _, _ in },
                flush: { .zero },
                drain: { _ in .zero },
                wait: { _, visitor throws(POSIX.Kernel.Completion.Error) -> POSIX.Kernel.Completion.Wait.End in
                    let wait = waits.withLock {
                        $0 += 1
                        return $0
                    }
                    switch wait {
                    case 1:
                        if failFirstWait { throw .submissionQueueFull }
                        return []

                    case 2:
                        visitor(POSIX.Kernel.Completion.Event(token: 2, result: .init(rawValue: 0)))
                        return .completions

                    case 3:
                        visitor(POSIX.Kernel.Completion.Event(token: 3, result: .init(rawValue: 0)))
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
            return POSIX.Kernel.Completion(
                driver: driver,
                wakeup: POSIX.Kernel.Wakeup.Channel(signal: { wakes.update { $0 += 1 } }),
                notification: nil,
                capabilities: .init()
            )
        }

        fileprivate static func touch(_ kernel: inout POSIX.Kernel.Completion) -> POSIX.Kernel.Completion.Event.Count {
            kernel.overflowCount
        }
    }

    extension Thread.Executor.Completion.Test.Unit {
        @Test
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

        @Test(.timeLimit(.minutes(1)))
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

        @Test
        func `a job on the executor reads and modifies its kernel`() async {
            let executor = Thread.Executor.Completion(
                kernel: Thread.Executor.Completion.Test.syntheticKernel()
            ) { _ in .continue }
            let counts = await Task(executorPreference: executor) {
                (executor.kernel.overflowCount, Thread.Executor.Completion.Test.touch(&executor.kernel))
            }.value
            #expect(counts.0 == .zero)
            #expect(counts.1 == .zero)
            executor.shutdown()
        }

        @Test(.timeLimit(.minutes(1)))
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

        @Test(.timeLimit(.minutes(1)))
        func `tick hands the events of each wait to its body`() throws {
            let seen = POSIX.Kernel.Thread.Test.Harness([POSIX.Kernel.Completion.Token]())
            let executor = Thread.Executor.Completion(
                kernel: Thread.Executor.Completion.Test.scriptedKernel(failFirstWait: false)
            ) { events in
                var tokens: [POSIX.Kernel.Completion.Token] = []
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

        @Test(.timeLimit(.minutes(1)))
        func `tick receives the wait error from its events, and halt ends the loop`() async throws {
            let failure = POSIX.Kernel.Thread.Test.Harness<POSIX.Kernel.Completion.Error?>(nil)
            let executor = Thread.Executor.Completion(
                kernel: Thread.Executor.Completion.Test.scriptedKernel(failFirstWait: true)
            ) { events in
                do throws(POSIX.Kernel.Completion.Error) {
                    try events { _ in }
                    return .continue
                } catch {
                    failure.update { $0 = error }
                    return .halt
                }
            }
            try failure.wait(until: { $0 != nil }, timeout: .seconds(10))
            executor.shutdown()
            #expect(failure.withLock { $0 } == .submissionQueueFull)
            #expect(executor.runtime == .terminated)
        }
    }

    extension Thread.Executor.Completion.Test.Unit {
        @Test(.timeLimit(.minutes(2)))
        func `each job runs once under many producers`() async {
            let executor = Thread.Executor.Completion(
                kernel: Thread.Executor.Completion.Test.syntheticKernel()
            ) { _ in .continue }
            let producers = 8
            let perProducer = 500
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
    extension Thread.Executor.Completion.Test.Unit {

        @Test(.timeLimit(.minutes(1)))
        func `high jobs run before an earlier low job, which runs within the fairness bound`() async {
            let executor = Thread.Executor.Completion(
                kernel: Thread.Executor.Completion.Test.syntheticKernel()
            ) { _ in .continue }
            let order = Thread.Executor.Test.Order()
            let hold = await order.hold(executor)
            let tasks = await order.enqueue(high: 40, on: executor) { Int(clamping: executor.hops.capture()) }
            order.release()
            await Thread.Executor.Test.Order.until { order.ran.count == 41 }
            #expect(order.isFair)
            await hold.value
            for task in tasks { await task.value }
            executor.shutdown()
        }
    }

#endif
