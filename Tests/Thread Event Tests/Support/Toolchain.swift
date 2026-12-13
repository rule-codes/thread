#if Event && Completion
    import Buffer
    import Thread_Event
    import Thread_Completion
    import Kernel
    import Memory
    import Synchronization
    import Thread
    enum Toolchain {}

    extension Toolchain {

        static var hasTaggedMetadataSIGSEGV: Bool {
            #if compiler(<6.4)
                return true
            #else
                return false
            #endif
        }
    }
#endif
