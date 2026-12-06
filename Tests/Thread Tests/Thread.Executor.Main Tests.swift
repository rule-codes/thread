import Testing
@testable import Thread

enum `Thread.Executor.Main Tests` {}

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
        #endif
    }
}
