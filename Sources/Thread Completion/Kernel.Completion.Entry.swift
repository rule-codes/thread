#if Completion
    import Kernel_Completion

    extension Kernel.Completion {

        // SAFETY: only the loop's thread touches an entry, and its continuation is resumed once, when the entry ends: with the event it was resolved with, else with none.
        @safe
        public struct Entry: ~Copyable {

            public let submission: Kernel.Completion.Submission

            @usableFromInline
            var descriptor: Kernel.Descriptor?

            public var cancelled = false

            private var event: Kernel.Completion.Event?

            private let continuation: UnsafeContinuation<Kernel.Completion.Event?, Never>

            public init(
                submission: Kernel.Completion.Submission,
                descriptor: consuming Kernel.Descriptor?,
                continuation: UnsafeContinuation<Kernel.Completion.Event?, Never>
            ) {
                self.submission = submission
                self.descriptor = descriptor
                unsafe self.continuation = continuation
            }

            deinit {
                unsafe continuation.resume(returning: event)
            }
        }
    }

    extension Kernel.Completion.Entry {

        public var id: Kernel.Completion.Token { submission.token }

        public consuming func resolve(with event: Kernel.Completion.Event) {
            self.event = event
        }

        public consuming func cancel() {}
    }

    extension Kernel.Completion.Entry: Swift.Sendable {}
#endif
