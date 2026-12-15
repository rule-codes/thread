#if Lease
    #if !os(Windows)
        public import Kernel_Completion

        extension Kernel.Lease {

            public enum Error: Swift.Error, Sendable, Equatable {

                case absent

                case size

                case exhausted

                case shutdown

                case cancelled

                case kernel(Kernel.Completion.Error)
            }
        }
    #endif
#endif
