#if Event
    #if os(macOS) || os(iOS) || os(tvOS) || os(watchOS) || os(visionOS) || os(Linux)
        import Async_Lifecycle
        import Either
        import Kernel
        import Kernel_Event

        extension Either where Left == Async.Lifecycle.Error, Right == Kernel.Event.Error {

            init(_ error: Kernel.Process.Descriptor.Error) {
                switch error {
                case .create(let code): self = .right(.platform(code))
                case .interrupted: self = .left(.cancelled)
                }
            }
        }
    #endif
#endif
