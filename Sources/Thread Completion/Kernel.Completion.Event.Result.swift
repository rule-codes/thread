#if Completion
    import Kernel_Completion

    extension Kernel.Completion.Event.Result {

        func moved() throws(Kernel.Completion.Failure) -> UInt32 {
            if let failure { throw Kernel.Completion.Failure(failure) }
            return UInt32(bitPattern: rawValue)
        }
    }
#endif
