#if Completion
    #if !os(Windows)
        import Kernel_Completion

        extension POSIX.Kernel.Completion {

            @frozen public struct Entry: ~Copyable {

                public let id: POSIX.Kernel.Completion.Token

                public let opcode: POSIX.Kernel.Completion.Submission.Opcode

                @usableFromInline
                var descriptor: POSIX.Kernel.Descriptor?

                public let flag: POSIX.Kernel.Completion.Cancellation

                var _continuation: CheckedContinuation<POSIX.Kernel.Completion.Event?, Never>?

                public init(
                    id: POSIX.Kernel.Completion.Token,
                    opcode: POSIX.Kernel.Completion.Submission.Opcode,
                    descriptor: consuming POSIX.Kernel.Descriptor?,
                    flag: POSIX.Kernel.Completion.Cancellation,
                    continuation: CheckedContinuation<POSIX.Kernel.Completion.Event?, Never>
                ) {
                    self.id = id
                    self.opcode = opcode
                    self.descriptor = descriptor
                    self.flag = flag
                    self._continuation = continuation
                }

                deinit {
                    guard let continuation = _continuation else { return }

                    continuation.resume(returning: nil)
                    preconditionFailure("Completion.Entry dropped without being resolved")
                }
            }
        }

        extension POSIX.Kernel.Completion.Entry {

            public consuming func resolve(with event: POSIX.Kernel.Completion.Event) {
                guard let continuation = _continuation else {
                    preconditionFailure("Completion.Entry holds its continuation until it is resolved")
                }
                continuation.resume(returning: event)
                _continuation = nil
            }

            public consuming func cancel() {
                guard let continuation = _continuation else {
                    preconditionFailure("Completion.Entry holds its continuation until it is resolved")
                }
                continuation.resume(returning: nil)
                _continuation = nil
            }
        }
    #endif
#endif
