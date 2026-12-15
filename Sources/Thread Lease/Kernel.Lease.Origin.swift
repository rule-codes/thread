#if Lease
    #if !os(Windows)
        package import Kernel_Completion
        package import Memory
        package import Pool_Bounded

        extension Kernel.Lease {

            package enum Origin: ~Copyable {

                case pool(Pool.Bounded<Memory.Heap>.Loan)

                case provided(Kernel.Completion.Buffer.Provided, Home)

                case registered(Kernel.Completion.Buffer.Registered.Slot, Home)
            }
        }
    #endif
#endif
