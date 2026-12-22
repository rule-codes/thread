#if Event
    import Kernel_Event

    #if !os(Windows)
        import Kernel

        extension Kernel.Event.Actor {

            enum Recovery: Equatable, Sendable {
                case retry
                case yieldAndRetry
                case halt
            }
        }

        extension Kernel.Event.Actor.Recovery {

            init(for error: Kernel.Event.Driver.Error) {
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
