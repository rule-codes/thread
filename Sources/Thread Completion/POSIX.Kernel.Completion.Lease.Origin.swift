#if Completion
    #if !os(Windows)
        import Kernel_Completion
        import Memory
        import Pool_Bounded

        extension POSIX.Kernel.Completion.Lease {

            enum Origin: ~Copyable {

                case pool(Pool.Bounded<Memory.Heap>.Loan)

                case provided(POSIX.Kernel.Completion.Buffer.Provided, Home)

                case registered(POSIX.Kernel.Completion.Buffer.Registered.Slot, Home)
            }
        }
    #endif
#endif
