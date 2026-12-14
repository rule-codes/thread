#if Event
    #if !os(Windows)
        public import Kernel

        extension POSIX.Kernel.Event {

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

        extension POSIX.Kernel.Event.Error: CustomStringConvertible {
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
        extension POSIX.Kernel.Event.Error {

            @inlinable
            package init(_ error: POSIX.Kernel.Event.Driver.Error) {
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

        extension POSIX.Kernel.Event.Error {

            @usableFromInline
            package init(_ error: POSIX.Kernel.IO.Read.Error) {
                self = error.code == .EPIPE ? .readClosed : .platform(error.code)
            }

            @usableFromInline
            package init(_ error: POSIX.Kernel.IO.Write.Error) {
                self = error.code == .EPIPE ? .writeClosed : .platform(error.code)
            }
        }

    #endif
#endif
