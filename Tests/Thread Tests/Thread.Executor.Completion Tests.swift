import Dispatch
import Kernel_Test_Support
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

        fileprivate static func syntheticKernel() -> Kernel.Completion {
            let wakes = Kernel.Thread.Test.Harness(0)
            let consumed = Kernel.Thread.Test.Box<Int>(0)
            let driver = Kernel.Completion.Driver(
                submit: { _, _ in },
                flush: {
                    let target = consumed.withLock { $0 } + 1

                    do {
                        try wakes.wait(until: { $0 >= target }, timeout: .seconds(1))
                        consumed.withLock { $0 = target }
                    } catch {}
                    return .zero
                },
                drain: { _ in .zero },
                wait: { _, _ in [] },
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

            do throws(Kernel.Thread.Error) {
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

        fileprivate static func scriptedKernel(failFirstFlush: Bool) -> Kernel.Completion {
            let wakes = Kernel.Thread.Test.Harness(0)
            let consumed = Kernel.Thread.Test.Box<Int>(0)
            let flushes = Kernel.Thread.Test.Box<Int>(0)
            let drains = Kernel.Thread.Test.Box<Int>(0)
            let driver = Kernel.Completion.Driver(
                submit: { _, _ in },
                flush: { () throws(Kernel.Completion.Error) -> Kernel.Completion.Submission.Count in
                    let flush = flushes.withLock {
                        $0 += 1
                        return $0
                    }
                    if failFirstFlush && flush == 1 { throw .submissionQueueFull }
                    if drains.withLock({ $0 }) < 3 { return .zero }
                    let target = consumed.withLock { $0 } + 1
                    do {
                        try wakes.wait(until: { $0 >= target }, timeout: .seconds(1))
                        consumed.withLock { $0 = target }
                    } catch {}
                    return .zero
                },
                drain: { visitor in
                    let drain = drains.withLock {
                        $0 += 1
                        return $0
                    }
                    switch drain {
                    case 2: visitor(Kernel.Completion.Event(token: 2, result: .init(rawValue: 0)))
                    case 3: visitor(Kernel.Completion.Event(token: 3, result: .init(rawValue: 0)))
                    default: return .zero
                    }
                    return 1
                },
                wait: { _, _ in [] },
                close: {}
            )
            return Kernel.Completion(
                driver: driver,
                wakeup: Kernel.Wakeup.Channel(signal: { wakes.update { $0 += 1 } }),
                notification: nil,
                capabilities: .init()
            )
        }

        fileprivate static func touch(_ kernel: inout Kernel.Completion) -> Kernel.Completion.Event.Count {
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

        @Test
        func `a job enqueued after shutdown runs inline and gives its value`() async {
            let executor = Thread.Executor.Completion(
                kernel: Thread.Executor.Completion.Test.syntheticKernel()
            ) { _ in .continue }
            executor.shutdown()
            let value = await Task(executorPreference: executor) { 42 }.value
            #expect(value == 42)
        }

        @Test(.timeLimit(.minutes(1)))
        func `tick hands the drained events to its body, from before and after the notification wait`() throws {
            let seen = Kernel.Thread.Test.Harness([Kernel.Completion.Token]())
            let executor = Thread.Executor.Completion(
                kernel: Thread.Executor.Completion.Test.scriptedKernel(failFirstFlush: false)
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

        @Test(.timeLimit(.minutes(1)))
        func `tick receives the flush error from its events, and halt ends the loop`() async throws {
            let failure = Kernel.Thread.Test.Harness<Kernel.Completion.Error?>(nil)
            let executor = Thread.Executor.Completion(
                kernel: Thread.Executor.Completion.Test.scriptedKernel(failFirstFlush: true)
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
            executor.shutdown()
            #expect(failure.withLock { $0 } == .submissionQueueFull)
            let value = await Task(executorPreference: executor) { 42 }.value
            #expect(value == 42)
        }
    }
#endif
