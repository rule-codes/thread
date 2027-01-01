#if canImport(Glibc)
    import Glibc
    import Kernel_Completion
    import Kernel_Event
    import Kernel_Thread
    import Standard_Library_Extensions_Test_Support
    import Testing

    @testable import Thread

    @Suite(.hang)
    struct `Thread.Executor.Handle Tests` {

        private static func mapped() -> Int? {
            guard let file = unsafe fopen("/proc/self/statm", "r") else { return nil }
            defer { unsafe fclose(file) }
            var pages: Int?
            while case let digit = unsafe fgetc(file), (0x30...0x39).contains(digit) {
                pages = (pages ?? 0) * 10 + Int(digit - 0x30)
            }
            return pages.map { $0 * sysconf(Int32(_SC_PAGESIZE)) }
        }

        private static func freesStacks<Source: _Concurrency.Clock<Duration>>(
            polling clock: Source,
            _ drop: (Kernel.Thread.Spawn.Options) -> Void
        ) async -> Bool {
            guard let before = mapped() else { return false }
            for _ in 0..<200 { drop(.init(stack: .init(size: 536_870_912))) }
            let freed = { mapped().map { $0 - before < 100 << 29 } ?? false }
            await Thread.Executor.Test.Order.until(polling: clock, freed)
            return freed()
        }

        @Test(.bug("https://github.com/rule-codes/Issues/issues/428"))
        func `the stacks of the threads of dropped executors are freed`() async {
            await Thread.Executor.Test.Turn.exit.take()
            defer { Thread.Executor.Test.Turn.exit.give() }

            await #expect(processExitsWith: .success) {
                let polling = await `Thread.Executor.Handle Tests`.freesStacks(polling: ContinuousClock()) { options in
                    _ = Thread.Executor.Polling(source: Thread.Executor.Polling.Test.syntheticSource(), thread: options) { _ in .continue }
                }
                precondition(polling, "Polling")
                let completion = await `Thread.Executor.Handle Tests`.freesStacks(polling: ContinuousClock()) { options in
                    _ = Thread.Executor.Completion(kernel: Thread.Executor.Completion.Test.syntheticKernel(), thread: options) { _ in .continue }
                }
                precondition(completion, "Completion")
            }
        }
    }
#endif
