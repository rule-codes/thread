#if Event && Completion
    import Kernel_Event
    import Buffer
    import Kernel
    import Memory
    import Synchronization
    import Thread
    #if !os(Windows)

        import Thread_Event

        import Thread_Completion

        extension Basic.Error {

            package init(_ failure: Kernel.Event.Failure) {
                switch failure {
                case .left(.cancelled):
                    self = .cancelled

                case .left(.shutdown):
                    self = .shutdown

                case .left(.timeout):
                    self = .timeout

                case .right(let eventError):
                    switch eventError {
                    case .platform(let code):
                        self = .platform(code)

                    case .invalidDescriptor:
                        self = .platform(.EBADF)

                    case .alreadyRegistered, .notRegistered, .deregistered:
                        self = .platform(.EINVAL)

                    case .readClosed, .writeClosed:
                        self = .brokenPipe

                    case .notConnected:
                        self = .platform(.EINVAL)
                    }
                }
            }
        }

    #endif
#endif
