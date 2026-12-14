#if Completion
    #if !os(Windows)
        import Kernel_Completion

        extension POSIX.Kernel.Completion.Lease {

            public enum Error: Swift.Error, Sendable, Equatable {

                case absent

                case size

                case exhausted

                case shutdown

                case cancelled

                case kernel(POSIX.Kernel.Completion.Error)
            }
        }
    #endif
#endif
