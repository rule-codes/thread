#if Event
    #if !os(Windows)
        import Kernel

        extension POSIX.Kernel.Event.Actor {

            enum Recovery: Equatable, Sendable {
                case retry
                case yieldAndRetry
                case halt
            }
        }

        extension POSIX.Kernel.Event.Actor.Recovery {

            init(for error: POSIX.Kernel.Event.Driver.Error) {
                switch error {
                case .platform(let code) where code == .EINTR:
                    self = .retry

                case .platform(let code) where code == .ENOMEM:
                    self = .yieldAndRetry

                case .platform(let code) where code == .EAGAIN:
                    self = .retry

                default:
                    self = .halt
                }
            }
        }

    #endif
#endif
