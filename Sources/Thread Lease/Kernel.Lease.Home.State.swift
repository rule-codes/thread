#if Lease
    #if !os(Windows)
        import Kernel_Completion
        import Memory

        extension Kernel.Lease.Home {

            struct State: ~Copyable, Sendable {

                var supply: Kernel.Completion.Buffer.Supply?

                var slots: Kernel.Completion.Buffer.Registered?
            }
        }
    #endif
#endif
