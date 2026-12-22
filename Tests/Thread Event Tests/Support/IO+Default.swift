#if Event && Completion
    import Kernel_Event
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
                if Kernel.IO.Uring.isSupported {
                    do throws(Kernel.Completion.Error) {
                        return .completions(on: try Kernel.Completion.Actor.shared())
                    } catch {}
                }
            #endif
            #if !os(Windows)
                do throws(Kernel.Event.Failure) {
                    return .events(on: try Kernel.Event.Actor.shared())
                } catch {}
            #endif
            return .blocking()
        }
    }
#endif
