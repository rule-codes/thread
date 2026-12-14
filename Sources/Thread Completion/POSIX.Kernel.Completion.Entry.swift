#if Completion
    #if !os(Windows)
        import Kernel_Completion

        extension POSIX.Kernel.Completion {

            // SAFETY: only the loop's thread touches an entry, and its continuation is resumed once: the entry is consumed when it is resolved or cancelled.
            @safe
            public struct Entry: ~Copyable {

                public let id: POSIX.Kernel.Completion.Token

                public let opcode: POSIX.Kernel.Completion.Submission.Opcode

                @usableFromInline
                var descriptor: POSIX.Kernel.Descriptor?

                public let group: POSIX.Kernel.Completion.Buffer.Group

                public let flags: POSIX.Kernel.Completion.Submission.Options

                public var cancelled = false

                var _continuation: UnsafeContinuation<POSIX.Kernel.Completion.Event?, Never>?

                public init(
                    id: POSIX.Kernel.Completion.Token,
                    opcode: POSIX.Kernel.Completion.Submission.Opcode,
                    descriptor: consuming POSIX.Kernel.Descriptor?,
                    group: POSIX.Kernel.Completion.Buffer.Group = .none,
                    continuation: UnsafeContinuation<POSIX.Kernel.Completion.Event?, Never>,
                    flags: POSIX.Kernel.Completion.Submission.Options = []
                ) {
                    self.id = id
                    self.opcode = opcode
                    self.descriptor = descriptor
                    self.group = group
                    self.flags = flags
                    unsafe self._continuation = continuation
                }

                deinit {
                    guard let continuation = unsafe _continuation else { return }

                    unsafe continuation.resume(returning: nil)
                    preconditionFailure("Completion.Entry dropped without being resolved")
                }
            }
        }

        extension POSIX.Kernel.Completion.Entry {

            public consuming func resolve(with event: POSIX.Kernel.Completion.Event) {
                guard let continuation = unsafe _continuation else {
                    preconditionFailure("Completion.Entry holds its continuation until it is resolved")
                }
                unsafe continuation.resume(returning: event)
                unsafe _continuation = nil
            }

            public consuming func cancel() {
                guard let continuation = unsafe _continuation else {
                    preconditionFailure("Completion.Entry holds its continuation until it is resolved")
                }
                unsafe continuation.resume(returning: nil)
                unsafe _continuation = nil
            }
        }
    #endif
#endif
