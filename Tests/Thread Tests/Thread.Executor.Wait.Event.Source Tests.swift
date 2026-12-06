import Testing
@testable import Thread

#if !os(Windows)

    extension Thread.Executor.Wait.Event.Source {
        @Suite
        struct Test {

            @Test
            func `Wait.Event namespace exists`() {

                _ = Thread.Executor.Wait.Event.self
            }
        }
    }

#endif
