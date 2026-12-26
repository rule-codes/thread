#if Event
    import Kernel_Event

    #if !os(Windows)
        import Kernel

        extension Kernel.Event.Registration {

            enum Message: Sendable {
                case cancel(Kernel.Event.ID, token: UInt64)
                case end(Kernel.Event.ID)
                case remove(Kernel.Event.ID)
            }
        }
    #endif
#endif
