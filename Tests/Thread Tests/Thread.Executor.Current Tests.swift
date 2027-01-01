#if !os(Windows)
    import Kernel_Thread
    import Standard_Library_Extensions_Test_Support
    import Testing

    @testable import Thread

    @Suite(.hang)
    struct `Thread.Executor.Current Tests` {

        @Test
        func `a process that has used up its thread-local slots stops where an executor needs its own`() async {
            await Thread.Executor.Test.Turn.exit.take()
            defer { Thread.Executor.Test.Turn.exit.give() }

            let result = await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
                var slots: [Kernel.Thread.Local<AnyObject>] = []
                do throws(Kernel.Thread.Error) {
                    while true { slots.append(try Kernel.Thread.Local<AnyObject>()) }
                } catch {}
                _ = Thread.Executor.Current.slot
                withExtendedLifetime(slots) {}
            }
            if _isDebugAssertConfiguration() {
                let message = result.map { Swift.String(decoding: $0.standardErrorContent, as: UTF8.self) } ?? ""
                #expect(message.contains("no thread-local slot for the executor a thread runs"))
            }
        }
    }
#endif
