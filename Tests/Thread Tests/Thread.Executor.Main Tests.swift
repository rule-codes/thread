import Kernel_Test_Support
import Testing
@testable import Thread

enum `Thread.Executor.Main Tests` {}

#if !(os(macOS) || os(iOS) || os(tvOS) || os(watchOS) || os(visionOS))
    private actor OnMain {
        nonisolated var unownedExecutor: UnownedSerialExecutor {
            unsafe Thread.Executor.Main.shared.asUnownedSerialExecutor()
        }

        func value() -> Int { 42 }

        func set(_ flag: Kernel.Thread.Test.Box<Bool>) {
            flag.withLock { $0 = true }
        }
    }
#endif

extension `Thread.Executor.Main Tests` {
    @Suite
    struct Test {
        @Test
        func `Main.shared returns an identity`() {
            let main = Thread.Executor.Main.shared
            _ = unsafe main.asUnownedSerialExecutor()
        }

        #if !(os(macOS) || os(iOS) || os(tvOS) || os(watchOS) || os(visionOS))
            @Test(.timeLimit(.minutes(1)))
            func `run while another thread runs Main.shared traps instead of sharing its queue`() async {
                await #expect(processExitsWith: .failure) {
                    let main = Thread.Executor.Main.shared
                    let thread = Kernel.Thread.Handle.Reference(
                        Kernel.Thread.trap { main.run() }
                    )
                    try await Task.sleep(for: .milliseconds(100))
                    main.run()
                    _ = thread
                }
            }

            @Test(.timeLimit(.minutes(1)))
            func `Main.shared runs jobs until stop, until its condition holds, and not after shutdown`() async throws {
                let main = Thread.Executor.Main.shared
                let actor = OnMain()

                let running = try Kernel.Thread.spawn { main.run() }
                #expect(await actor.value() == 42)
                main.stop()
                try running.join()

                let flag = Kernel.Thread.Test.Box(false)
                let until = try Kernel.Thread.spawn {
                    main.run(until: { flag.withLock { $0 } })
                }
                await actor.set(flag)
                try until.join()
                #expect(flag.withLock { $0 })

                main.shutdown()
                main.run()
                main.run(until: { false })
            }

            @Test(.timeLimit(.minutes(1)))
            func `enqueue on Main.shared after shutdown traps instead of dropping the job`() async {
                await #expect(processExitsWith: .failure) {
                    Thread.Executor.Main.shared.shutdown()
                    _ = await OnMain().value()
                }
            }
        #endif
    }
}
