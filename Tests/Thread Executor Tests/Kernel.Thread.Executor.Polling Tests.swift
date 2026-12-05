import Dispatch
import Kernel_Test_Support
import Testing

@testable import Thread_Executor

#if !os(Windows)

    extension Kernel.Thread.Executor.Polling {
        enum Test {
            @Suite struct Unit {}
            @Suite struct `Edge Case` {}
        }
    }

    extension Kernel.Thread.Executor.Polling.Test {

        fileprivate static func syntheticSource() -> Kernel.Event.Source {
            let wakes = Kernel.Thread.Test.Harness(0)
            let consumed = Kernel.Thread.Test.Box<Int>(0)
            let driver = Kernel.Event.Driver(
                add: { _, _, _ in },
                modify: { _, _, _, _ in },
                remove: { _, _, _ in },
                arm: { _, _, _ in },
                poll: { _, _ in
                    let target = consumed.withLock { $0 } + 1

                    do { try wakes.wait(until: { $0 >= target }, timeout: .seconds(1)) } catch {}
                    consumed.withLock { $0 = target }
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

    extension Kernel.Thread.Executor.Polling.Test.Unit {
        @Test
        func `Polling.Outcome enum exists`() {
            _ = Kernel.Thread.Executor.Polling.Outcome.continue
            _ = Kernel.Thread.Executor.Polling.Outcome.halt
        }

        @Test
        func `construct and shutdown with synthetic source completes`() {
            let executor = unsafe Kernel.Thread.Executor.Polling(
                source: Kernel.Thread.Executor.Polling.Test.syntheticSource()
            ) { _ in .continue }
            executor.shutdown()

        }
    }

    extension Kernel.Thread.Executor.Polling.Test.Unit {
        @Test
        func `construct and shutdown with the platform source completes`() throws {
            let executor = unsafe Kernel.Thread.Executor.Polling(source: try Kernel.Event.Source.platform()) { _ in .continue }
            executor.shutdown()
            executor.shutdown()
        }

        @Test
        func `a task on the platform source runs and gives its value`() async throws {
            let executor = unsafe Kernel.Thread.Executor.Polling(source: try Kernel.Event.Source.platform()) { _ in .continue }
            let value = await Task(executorPreference: executor) { 42 }.value
            #expect(value == 42)
            executor.shutdown()
        }
    }

    extension Kernel.Thread.Executor.Polling.Test.`Edge Case` {

        @Test
        func `enqueue during shutdown drain never overlaps a still-draining job`() async throws {
            struct State {
                var job1Running = false
                var releaseJob1 = false
            }
            let harness = Kernel.Thread.Test.Harness(State())
            let executor = unsafe Kernel.Thread.Executor.Polling(
                source: Kernel.Thread.Executor.Polling.Test.syntheticSource()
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

    extension Kernel.Thread.Executor.Polling.Test.Unit {
        @Test
        func `each polling executor's thread lives while it is held and ends when its last reference goes, without shutdown`() async {
            let ended = DispatchSemaphore(value: 0)
            var held = (0..<50).map { _ in
                unsafe Kernel.Thread.Executor.Polling(source: Kernel.Thread.Executor.Polling.Test.syntheticSource()) { _ in .continue }
            }
            for executor in held {
                #expect(await Kernel.Thread.Executor.Test.Ending.plant(on: executor, ended))
            }
            #expect(Kernel.Thread.Executor.Test.Ending.count(ended, 1, within: 0) == 0)
            held.removeAll()
            #expect(Kernel.Thread.Executor.Test.Ending.count(ended, 50, within: 10) == 50)
        }
    }
#endif
