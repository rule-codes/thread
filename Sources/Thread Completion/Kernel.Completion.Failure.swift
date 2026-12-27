#if Completion
    extension Kernel.Completion {

        @frozen public enum Failure: Swift.Error, Equatable {

            case cancelled

            case shutdown

            case invalidDescriptor

            case tooManyOpen

            case platform(Error::Error.Code)

            case kernel(Kernel.Completion.Error)
        }
    }

    extension Kernel.Completion.Failure {

        public init(_ error: Kernel.Descriptor.Duplicate.Error) {
            switch error {
            case .handle: self = .invalidDescriptor
            case .tooManyOpen: self = .tooManyOpen
            case .platform(let e): self = .platform(e.code)
            }
        }

        #if !os(Windows)
            init(_ error: Kernel.Lease.Error) {
                switch error {
                case .kernel(let error): self = .kernel(error)
                case .exhausted: self = .kernel(.exhausted)
                case .absent, .size, .shutdown, .cancelled: self = .kernel(.invalidSlot)
                }
            }
        #endif

        public init(_ error: Error::Error) {
            self = .platform(error.code)
        }
    }

    extension Kernel.Completion.Failure: Swift.Hashable {}
#endif
