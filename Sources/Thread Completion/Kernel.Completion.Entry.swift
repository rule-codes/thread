#if Completion
    #if !os(Windows)
        import Kernel_Completion

        extension Kernel.Completion {

            // SAFETY: only the loop's thread touches an entry, and its continuation is resumed once: the entry is consumed when it is resolved or cancelled.
            @safe
            public struct Entry: ~Copyable {

                public let id: Kernel.Completion.Token

                public let opcode: Kernel.Completion.Submission.Opcode

                @usableFromInline
                var descriptor: Kernel.Descriptor?

                public let group: Kernel.Completion.Buffer.Group

                public let flags: Kernel.Completion.Submission.Options

                public var cancelled = false

                var _continuation: UnsafeContinuation<Kernel.Completion.Event?, Never>?

                public init(
                    id: Kernel.Completion.Token,
                    opcode: Kernel.Completion.Submission.Opcode,
                    descriptor: consuming Kernel.Descriptor?,
                    group: Kernel.Completion.Buffer.Group = .none,
                    continuation: UnsafeContinuation<Kernel.Completion.Event?, Never>,
                    flags: Kernel.Completion.Submission.Options = []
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

        extension Kernel.Completion.Entry {

            public consuming func resolve(with event: Kernel.Completion.Event) {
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

#if (!os(Windows))
    extension Kernel.Completion.Entry: Swift.Sendable {}
#endif
