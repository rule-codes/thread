#if Lease
    #if os(Windows)
        import Kernel
    #else
        package import Kernel_Completion
    #endif
    package import Memory
    package import Pool_Bounded

    extension Kernel.Lease {

        package enum Origin: ~Copyable {

            case pool(Pool.Bounded<Memory.Heap>.Loan)

            #if !os(Windows)
                case provided(Kernel.Completion.Buffer.Provided, Home)

                case registered(Kernel.Completion.Buffer.Registered.Slot, Home)
            #endif
        }
    }
#endif
