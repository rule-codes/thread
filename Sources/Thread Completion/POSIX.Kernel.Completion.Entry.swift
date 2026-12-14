#if Completion
    #if !os(Windows)
        import Kernel_Completion

        extension POSIX.Kernel.Completion {

            @frozen public struct Entry: ~Copyable {

                public let id: POSIX.Kernel.Completion.Token

                public let opcode: POSIX.Kernel.Completion.Submission.Opcode

                @usableFromInline
                var descriptor: POSIX.Kernel.Descriptor?

                public let group: POSIX.Kernel.Completion.Buffer.Group

                public let flags: POSIX.Kernel.Completion.Submission.Options

                public let flag: POSIX.Kernel.Completion.Cancellation

                var _continuation: CheckedContinuation<POSIX.Kernel.Completion.Event?, Never>?

                public init(
                    id: POSIX.Kernel.Completion.Token,
                    opcode: POSIX.Kernel.Completion.Submission.Opcode,
                    descriptor: consuming POSIX.Kernel.Descriptor?,
                    group: POSIX.Kernel.Completion.Buffer.Group = .none,
                    flag: POSIX.Kernel.Completion.Cancellation,
                    continuation: CheckedContinuation<POSIX.Kernel.Completion.Event?, Never>,
                    flags: POSIX.Kernel.Completion.Submission.Options = []
                ) {
                    self.id = id
                    self.opcode = opcode
                    self.descriptor = descriptor
                    self.group = group
                    self.flags = flags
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
