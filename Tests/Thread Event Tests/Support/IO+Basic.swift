#if Event && Completion
    import Buffer
    import Thread_Event
    import Thread_Completion
    import Kernel
    import Memory
    import Span
    import Synchronization
    import Thread

    extension IO where Capabilities == Basic.Capabilities {

        func read(
            from fd: borrowing Kernel::Kernel.Descriptor,
            into output: inout Span<Byte>.Output
        ) async throws(Basic.Error) -> Cardinal {
            try await capabilities.read(fd, &output)
        }

        func write(
            to fd: borrowing Kernel::Kernel.Descriptor,
            from bytes: Span<Byte>
        ) async throws(Basic.Error) -> Cardinal {
            try await capabilities.write(fd, bytes)
        }

        func close(_ fd: consuming Kernel::Kernel.Descriptor) async {
            await capabilities.close(consume fd)
        }

        func ready(
            from fd: borrowing Kernel::Kernel.Descriptor,
            interest: Kernel::Kernel.Event.Interest
        ) async throws(Basic.Error) {
            try await capabilities.ready(fd, interest)
        }
    }

    extension IO where Capabilities == Basic.Capabilities {

        func read(
            from fd: borrowing Kernel::Kernel.Descriptor,
            into buffer: UnsafeMutableRawBufferPointer
        ) async throws(Basic.Error) -> Cardinal {
            var output = unsafe Span<Byte>.Output(
                buffer: buffer.assumingMemoryBound(to: Byte.self),
                initializedCount: 0
            )
            return try await read(from: fd, into: &output)
        }

        func write(
            to fd: borrowing Kernel::Kernel.Descriptor,
            from buffer: UnsafeRawBufferPointer
        ) async throws(Basic.Error) -> Cardinal {
            try await write(to: fd, from: unsafe Span<Byte>(_unsafeBytes: buffer))
        }
    }
#endif
