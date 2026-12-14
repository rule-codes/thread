#if Lease
    #if !os(Windows)
        package import Kernel_Completion
        package import Memory
        package import Pool_Bounded

        extension POSIX.Kernel.Lease {

            package enum Origin: ~Copyable {

                case pool(Pool.Bounded<Memory.Heap>.Loan)

                case provided(POSIX.Kernel.Completion.Buffer.Provided, Home)

                case registered(POSIX.Kernel.Completion.Buffer.Registered.Slot, Home)
            }
        }
    #endif
#endif
