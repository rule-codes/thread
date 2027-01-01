#if !os(Windows)
    import Kernel_Thread
    import Standard_Library_Extensions_Test_Support
    import Testing

    @testable import Thread

    @Suite(.hang)
    struct `Kernel.Thread.trap Tests` {

        @Test
        func `a thread that starts gets its value`() throws {
            let handle = Kernel.Thread.trap(.init(), 42) { value in precondition(value == 42) }
            try handle.join()
        }

        @Test
        func `a thread that the system refuses stops the process`() async {
            await #expect(processExitsWith: .failure) {
                _ = Kernel.Thread.trap(.init(stack: .init(size: 1)), 42) { _ in }
            }
        }
    }
#endif
