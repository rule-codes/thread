#if Completion
    #if !os(Windows)

        extension POSIX.Kernel.Completion {

            @frozen public enum Failure: Swift.Error, Equatable {

                case cancelled

                case invalidDescriptor

                case tooManyOpen

                case platform(Error::Error.Code)

                case kernel(POSIX.Kernel.Completion.Error)
            }
        }

        extension POSIX.Kernel.Completion.Failure {

            public init(_ error: POSIX.Kernel.Descriptor.Duplicate.Error) {
                switch error {
                case .handle: self = .invalidDescriptor
                case .tooManyOpen: self = .tooManyOpen
                case .platform(let e): self = .platform(e.code)
                }
            }

            public init(_ error: Error::Error) {
                self = .platform(error.code)
            }
        }

    #endif
#endif
