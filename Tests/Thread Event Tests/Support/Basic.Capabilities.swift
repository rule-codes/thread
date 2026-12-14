#if Event && Completion
    import Buffer
    import Thread_Event
    import Thread_Completion
    import Kernel
    import Memory
    import Span
    import Synchronization
    import Thread

    extension Basic {

        struct Capabilities: Sendable {

            let read:
                @Sendable (
                    borrowing POSIX.Kernel.Descriptor,
                    inout Span<Byte>.Output
                ) async throws(Basic.Error) -> Cardinal

            let write:
                @Sendable (
                    borrowing POSIX.Kernel.Descriptor,
                    Span<Byte>
                ) async throws(Basic.Error) -> Cardinal

            let close: @Sendable (consuming POSIX.Kernel.Descriptor) async -> Void

            let ready:
                @Sendable (
                    borrowing POSIX.Kernel.Descriptor,
                    POSIX.Kernel.Event.Interest
                ) async throws(Basic.Error) -> Void

            init(
                read:
                    @Sendable @escaping (
                        borrowing POSIX.Kernel.Descriptor,
                        inout Span<Byte>.Output
                    ) async throws(Basic.Error) -> Cardinal,
                write:
                    @Sendable @escaping (
                        borrowing POSIX.Kernel.Descriptor,
                        Span<Byte>
                    ) async throws(Basic.Error) -> Cardinal,
                close: @Sendable @escaping (consuming POSIX.Kernel.Descriptor) async -> Void,
                ready:
                    @Sendable @escaping (
                        borrowing POSIX.Kernel.Descriptor,
                        POSIX.Kernel.Event.Interest
                    ) async throws(Basic.Error) -> Void
            ) {
                self.read = read
                self.write = write
                self.close = close
                self.ready = ready
            }
        }
    }
#endif
