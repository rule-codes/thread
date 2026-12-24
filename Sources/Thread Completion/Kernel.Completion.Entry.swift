#if Completion
    import Kernel_Completion

    extension Kernel.Completion {

        // SAFETY: only the loop's thread touches an entry, and its continuation is resumed once: the entry is consumed when it is resolved or cancelled.
        @safe
        public struct Entry: ~Copyable {

            public let submission: Kernel.Completion.Submission

            @usableFromInline
            var descriptor: Kernel.Descriptor?

            public var cancelled = false

            var _continuation: UnsafeContinuation<Kernel.Completion.Event?, Never>?

            public init(
                submission: Kernel.Completion.Submission,
                descriptor: consuming Kernel.Descriptor?,
                continuation: UnsafeContinuation<Kernel.Completion.Event?, Never>
            ) {
                self.submission = submission
                self.descriptor = descriptor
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

        public var id: Kernel.Completion.Token { submission.token }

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

    extension Kernel.Completion.Entry: Swift.Sendable {}
#endif
