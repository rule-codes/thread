#if Lease
    #if !os(Windows)
        import Kernel_Completion
        import Memory

        extension Kernel.Lease.Home {

            struct State: ~Copyable, Sendable {

                // SAFETY: the ring holds callbacks of the driver that are not Sendable; the state lies in the `Mutex` of the home, so one thread at a time reaches them.
                nonisolated(unsafe) var supply: Kernel.Completion.Buffer.Supply?

                // SAFETY: the slots hold callbacks of the driver that are not Sendable; the state lies in the `Mutex` of the home, so one thread at a time reaches them.
                nonisolated(unsafe) var slots: Kernel.Completion.Buffer.Registered?

                var ring = 0

                var size: Memory.Address.Count = .zero
            }
        }
    #endif
#endif
