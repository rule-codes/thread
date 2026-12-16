#if Event && Completion
    import Buffer
    import Kernel
    import Memory
    import Synchronization
    import Thread
    #if !os(Windows)

        import Thread_Event

        import Thread_Completion

        extension Basic.Error {

            package init(_ failure: Kernel.Completion.Failure) {
                switch failure {
                case .cancelled:
                    self = .cancelled

                case .shutdown:
                    self = .shutdown

                case .invalidDescriptor:
                    self = .platform(.EBADF)

                case .tooManyOpen:
                    self = .platform(.EMFILE)

                case .platform(let code):
                    self = code == Error::Error.Code.EPIPE ? .brokenPipe : .platform(code)

                case .kernel:
                    self = .platform(.EIO)
                }
            }
        }

    #endif
#endif
