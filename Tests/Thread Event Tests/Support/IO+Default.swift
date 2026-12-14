#if Event && Completion
    import Buffer
    import Thread_Event
    import Thread_Completion
    import Kernel
    import Memory
    import Synchronization
    import Thread

    #if os(Linux)
        import Linux_Kernel
    #endif

    extension IO where Capabilities == Basic.Capabilities {

        static func `default`() -> IO<Basic.Capabilities> {
            #if os(Linux)
                if Linux.Kernel.IO.Uring.isSupported {
                    do throws(POSIX.Kernel.Completion.Error) {
                        return .completions(on: try POSIX.Kernel.Completion.Actor.shared())
                    } catch {}
                }
            #endif
            #if !os(Windows)
                do throws(POSIX.Kernel.Event.Failure) {
                    return .events(on: try POSIX.Kernel.Event.Actor.shared())
                } catch {}
            #endif
            return .blocking()
        }
    }
#endif
