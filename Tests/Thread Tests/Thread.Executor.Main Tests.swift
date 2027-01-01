import Kernel_Test_Support
import Kernel_Thread
import Standard_Library_Extensions_Test_Support
import Testing

@testable import Thread

#if os(Windows)
    import Microsoft_Windows_32_Message
#endif

@Suite
struct `Thread.Executor.Main Tests` {}

#if !(os(macOS) || os(iOS) || os(tvOS) || os(watchOS) || os(visionOS))
    private actor OnMain {
        nonisolated var unownedExecutor: UnownedSerialExecutor {
            unsafe Thread.Executor.Main.shared.asUnownedSerialExecutor()
        }

        private var calls = 0

        func value() -> Int {
            calls += 1
            return 42
        }

        func set(_ flag: Kernel.Thread.Test.Box<Bool>) {
            flag.withLock { $0 = true }
        }
    }

    private actor MainTally {
        nonisolated var unownedExecutor: UnownedSerialExecutor {
            unsafe Thread.Executor.Main.shared.asUnownedSerialExecutor()
        }

        var runs = [Int](repeating: 0, count: 4_000)

        func mark(_ slot: Int) { runs[slot] += 1 }
    }
#endif

#if os(Windows)
    extension OnMain {
        func quit() {
            Microsoft.Windows32.Message.Queue.quit()
        }
    }
#endif

extension `Thread.Executor.Main Tests` {
    @Test
    func `Main.shared returns an identity`() {
        let main = Thread.Executor.Main.shared
        _ = unsafe main.asUnownedSerialExecutor()
    }

    #if !(os(macOS) || os(iOS) || os(tvOS) || os(watchOS) || os(visionOS))
        @Test
        func `run while another thread runs Main.shared is refused, and the first goes on`() async {
            await Thread.Executor.Test.Turn.exit.take()
            defer { Thread.Executor.Test.Turn.exit.give() }

            await #expect(processExitsWith: .success) {
                let main = Thread.Executor.Main.shared
                let thread = try Thread.Executor.Test.spawn { try main.run() }
                #expect(await OnMain().value() == 42)
                #expect(throws: Thread.Executor.Error.running) { try main.run() }
                #expect(main.runtime == .running)
                main.stop()
                try thread.join()
            }
        }

        @Test(.hang)
        func `Main.shared runs jobs until stop, until its condition holds, and not after shutdown`() async throws {
            let main = Thread.Executor.Main.shared
            let actor = OnMain()

            let running = try Thread.Executor.Test.spawn { try main.run() }
            #expect(await actor.value() == 42)
            main.stop()
            try running.join()

            let flag = Kernel.Thread.Test.Box(false)
            let until = try Kernel.Thread.spawn {
                Thread.Executor.Test.drive { try main.run(until: { flag.withLock { $0 } }) }
            }
            await actor.set(flag)
            try until.join()
            #expect(flag.withLock { $0 })

            main.shutdown()
            #expect(main.runtime == .terminated)
            Thread.Executor.Test.drive { try main.run() }
            Thread.Executor.Test.drive { try main.run(until: { false }) }
        }

        @Test
        func `high jobs on Main.shared run before an earlier low job, which runs within the fairness bound`() async {
            await Thread.Executor.Test.Turn.exit.take()
            defer { Thread.Executor.Test.Turn.exit.give() }

            let result = await #expect(processExitsWith: .success, observing: [\.standardOutputContent]) {
                let main = Thread.Executor.Main.shared
                let order = Thread.Executor.Test.Order()
                _ = await order.enqueue(high: 40, on: main)
                let running = try Thread.Executor.Test.spawn { try main.run(until: { order.ran.count == 41 }) }
                try running.join()
                print(order.isFair ? "fair" : "Main.shared ran \(order.ran)")
            }
            let report = result.map { Swift.String(decoding: $0.standardOutputContent, as: UTF8.self) } ?? ""
            #expect(report.split(whereSeparator: \.isNewline) == ["fair"], "\(report)")
        }

        @Test
        func `each job runs once on Main.shared under many producers`() async {
            await Thread.Executor.Test.Turn.exit.take()
            defer { Thread.Executor.Test.Turn.exit.give() }

            await #expect(processExitsWith: .success) {
                let main = Thread.Executor.Main.shared
                let running = try Thread.Executor.Test.spawn { try main.run() }
                let tally = MainTally()
                await withTaskGroup(of: Void.self) { group in
                    for producer in 0..<8 {
                        group.addTask {
                            var tasks: [Task<Void, Never>] = []
                            for index in 0..<500 {
                                let slot = producer * 500 + index
                                tasks.append(Task { await tally.mark(slot) })
                            }
                            for task in tasks { await task.value }
                        }
                    }
                }
                let counts = await tally.runs
                precondition(counts.allSatisfy { $0 == 1 }, "a job on Main.shared ran not exactly once")
                main.stop()
                try running.join()
            }
        }

        #if os(Windows)
            @Test
            func `a quit message posted on the thread of Main.shared ends its run`() async {
                await Thread.Executor.Test.Turn.exit.take()
                defer { Thread.Executor.Test.Turn.exit.give() }

                await #expect(processExitsWith: .success) {
                    let main = Thread.Executor.Main.shared
                    let running = try Thread.Executor.Test.spawn { try main.run() }
                    await OnMain().quit()
                    try running.join()
                }
            }
        #endif

        @Test
        func `checkIsolated off the thread that runs Main.shared traps and names the executor`() async {
            await Thread.Executor.Test.Turn.exit.take()
            defer { Thread.Executor.Test.Turn.exit.give() }

            let result = await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
                Thread.Executor.Main.shared.checkIsolated()
            }
            if _isDebugAssertConfiguration() {
                let message = result.map { Swift.String(decoding: $0.standardErrorContent, as: UTF8.self) } ?? ""
                #expect(message.contains("Thread.Executor.Main: expected current thread"))
            }
        }

        @Test
        func `enqueue on Main.shared after shutdown traps and names the executor`() async {
            await Thread.Executor.Test.Turn.exit.take()
            defer { Thread.Executor.Test.Turn.exit.give() }

            let result = await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
                Thread.Executor.Main.shared.shutdown()
                _ = await OnMain().value()
            }
            if _isDebugAssertConfiguration() {
                let message = result.map { Swift.String(decoding: $0.standardErrorContent, as: UTF8.self) } ?? ""
                #expect(message.contains("Thread.Executor.Main.enqueue(_:) after shutdown() closed its inbox"))
            }
        }
    #endif
}
