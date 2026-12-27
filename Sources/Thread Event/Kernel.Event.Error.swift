#if Event
    #if !os(Windows)
        public import Kernel_Event
        import Kernel

        extension Kernel.Event {

            @frozen public enum Error: Swift.Error, Equatable, Hashable {

                case platform(Error::Error.Code)

                case invalidDescriptor

                case alreadyRegistered

                case notRegistered

                case deregistered

                case readClosed

                case writeClosed

                case notConnected
            }
        }

        extension Kernel.Event.Error: CustomStringConvertible {
            public var description: Swift.String {
                switch self {
                case .platform(let code):
                    return "Platform error (\(code))"

                case .invalidDescriptor:
                    return "Invalid descriptor"

                case .alreadyRegistered:
                    return "Already registered"

                case .notRegistered:
                    return "Not registered"

                case .deregistered:
                    return "Deregistered while operation pending"

                case .readClosed:
                    return "Read side closed"

                case .writeClosed:
                    return "Write side closed"

                case .notConnected:
                    return "Socket not connected"
                }
            }
        }

    #endif

    #if !os(Windows)
        extension Kernel.Event.Error {

            @inlinable
            package init(_ error: Kernel.Event.Driver.Error) {
                switch error {
                case .platform(let code):
                    self = .platform(code)

                case .invalidDescriptor:
                    self = .invalidDescriptor

                case .notRegistered:
                    self = .notRegistered

                case .unsupportedPlatform:
                    self = .platform(.ENOTSUP)
                }
            }
        }

        extension Kernel.Event.Error {

            @usableFromInline
            package init(_ error: Kernel.IO.Read.Error) {
                self = error.code == .EPIPE ? .readClosed : .platform(error.code)
            }

            @usableFromInline
            package init(_ error: Kernel.IO.Write.Error) {
                self = error.code == .EPIPE ? .writeClosed : .platform(error.code)
            }
        }

        extension Kernel.Event.Error {

            init(_ error: Kernel.File.Control.Error) {
                switch error {
                case .handle: self = .invalidDescriptor
                case .platform(let error): self = .platform(error.code)
                }
            }

            init(_ error: Kernel.Descriptor.Duplicate.Error) {
                switch error {
                case .handle: self = .invalidDescriptor
                case .tooManyOpen: self = .platform(.EMFILE)
                case .platform(let error): self = .platform(error.code)
                }
            }
        }

    #endif
#endif
