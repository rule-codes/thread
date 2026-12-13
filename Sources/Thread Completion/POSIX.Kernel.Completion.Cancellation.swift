#if Completion
    #if !os(Windows)
        import Synchronization

        extension POSIX.Kernel.Completion {

            public final class Cancellation: Sendable {
                private let _value = Atomic<Bool>(false)

                public init() {}

                deinit {}
            }
        }

        extension POSIX.Kernel.Completion.Cancellation {

            public func set() {
                _value.store(true, ordering: .releasing)
            }

            public var isSet: Bool {
                _value.load(ordering: .acquiring)
            }
        }
    #endif
#endif
