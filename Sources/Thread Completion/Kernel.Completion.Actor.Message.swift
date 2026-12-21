#if Completion
    #if !os(Windows)
        import Kernel_Completion

        extension Kernel.Completion.Actor {

            enum Message: Sendable {
                case cancel(Kernel.Completion.Token)
                #if os(Linux)
                    case stop(Kernel.Completion.Actor.Series)
                    case abandon(Kernel.Completion.Actor.Series)
                #endif
            }
        }
    #endif
#endif
