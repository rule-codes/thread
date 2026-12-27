#if Completion
    #if os(Linux)
        import Kernel_Completion

        extension Kernel.Completion.Actor {

            // SAFETY: the continuation it holds is resumed once: the notice leaves the table before it is resumed.
            @safe
            enum Notice {
                case expected
                case awaited(UnsafeContinuation<Void, Never>)
            }
        }
    #endif
#endif
