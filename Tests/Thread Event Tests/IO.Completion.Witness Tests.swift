#if Event && Completion
    import Kernel_Event
    import Buffer
    import Thread_Event
    import Thread_Completion
    import Synchronization
    import Thread
    #if !os(Windows)

        import Testing
        @_spi(Syscall) import Kernel
        import Memory
        import Span

        enum `Witness Tests` {
            @Suite(
                .disabled(
                    if: Toolchain.hasTaggedMetadataSIGSEGV,

                )
            )
            struct Witness {
                @Suite struct `Integration` {
                    @Test(.timeLimit(.minutes(1))) func `pipe read/write round-trip`() async throws {
                        let io = try IO.preferred()
                        let pipe = try Kernel.Pipe.pipe()
                        try Kernel.File.Control.set(pipe.read, blocking: .disabled)

                        let payload: [UInt8] = [0xDE, 0xAD, 0xBE, 0xEF, 0xCA, 0xFE, 0xBA, 0xBE]

                        let writePtr = UnsafeMutableRawBufferPointer.allocate(
                            byteCount: payload.count,
                            alignment: 1
                        )
                        defer { unsafe writePtr.deallocate() }
                        for (i, byte) in payload.enumerated() { unsafe writePtr[i] = byte }
                        let writeBuffer = unsafe Span<Byte>(_unsafeBytes: UnsafeRawBufferPointer(writePtr))

                        let written = try await io.write(to: pipe.write, from: writeBuffer)
                        #expect(written == Cardinal(UInt(payload.count)))

                        let readPtr = UnsafeMutableRawBufferPointer.allocate(
                            byteCount: 1024,
                            alignment: 1
                        )
                        defer { unsafe readPtr.deallocate() }
                        var readBuffer = unsafe Span<Byte>.Output(buffer: readPtr.assumingMemoryBound(to: Byte.self), initializedCount: 0)

                        let n = try await io.read(from: pipe.read, into: &readBuffer)
                        #expect(n == Cardinal(UInt(payload.count)))

                        let received = (0..<Int(clamping: n)).map { i in unsafe readPtr[i] }
                        #expect(received == payload)
                    }

                    @Test(.timeLimit(.minutes(1))) func `ready fires on pre-filled pipe`() async throws {
                        let io = try IO.preferred()
                        let pipe = try Kernel.Pipe.pipe()
                        try Kernel.File.Control.set(pipe.read, blocking: .disabled)

                        let oneByte = UnsafeMutableRawBufferPointer.allocate(
                            byteCount: 1,
                            alignment: 1
                        )
                        defer { unsafe oneByte.deallocate() }
                        unsafe oneByte[0] = 0x42

                        _ = unsafe try await io.write(
                            to: pipe.write,
                            from: UnsafeRawBufferPointer(oneByte)
                        )

                        try await io.ready(from: pipe.read, interest: .read)

                        let n = unsafe try await io.read(
                            from: pipe.read,
                            into: oneByte
                        )
                        #expect(n == 1)
                        #expect(unsafe oneByte[0] == 0x42)
                    }

                    @Test(.timeLimit(.minutes(1))) func `ready is single-shot across calls`() async throws {
                        let io = try IO.preferred()
                        let pipe = try Kernel.Pipe.pipe()
                        try Kernel.File.Control.set(pipe.read, blocking: .disabled)

                        let oneByte = UnsafeMutableRawBufferPointer.allocate(
                            byteCount: 1,
                            alignment: 1
                        )
                        defer { unsafe oneByte.deallocate() }

                        unsafe oneByte[0] = 0x01
                        _ = unsafe try await io.write(
                            to: pipe.write,
                            from: UnsafeRawBufferPointer(oneByte)
                        )
                        unsafe oneByte[0] = 0x02
                        _ = unsafe try await io.write(
                            to: pipe.write,
                            from: UnsafeRawBufferPointer(oneByte)
                        )

                        try await io.ready(from: pipe.read, interest: .read)
                        _ = unsafe try await io.read(
                            from: pipe.read,
                            into: oneByte
                        )

                        try await io.ready(from: pipe.read, interest: .read)
                        _ = unsafe try await io.read(
                            from: pipe.read,
                            into: oneByte
                        )
                    }

                    @Test(.timeLimit(.minutes(1))) func `close completes without error`() async throws {
                        let io = try IO.preferred()
                        let pipe = try Kernel.Pipe.pipe()
                        let duped = try Kernel.Descriptor.Duplicate.duplicate(pipe.write)
                        await io.close(consume duped)
                    }
                }

                @Suite struct `Edge Case` {
                    @Test(.timeLimit(.minutes(1)))
                    func `read returns only after original and cancel CQEs`() async throws {
                        let (actor, backend) = Kernel.Completion.Actor.fake()
                        backend.response = { submission in
                            guard case .cancel(let target) = submission.opcode else {
                                return []
                            }
                            return [
                                Kernel.Completion.Event(
                                    token: target,
                                    result: .init(rawValue: -125)
                                ),
                                Kernel.Completion.Event(
                                    token: submission.token,
                                    result: .init(rawValue: 0)
                                ),
                            ]
                        }
                        let io = IO.completions(on: actor)

                        let task = Task {
                            let pipe = try Kernel.Pipe.pipe()
                            let readPtr = UnsafeMutableRawBufferPointer.allocate(
                                byteCount: 16,
                                alignment: 1
                            )
                            defer { unsafe readPtr.deallocate() }
                            return unsafe try await io.read(
                                from: pipe.read,
                                into: readPtr
                            )
                        }

                        while backend.submissions.isEmpty {
                            try await Task.sleep(for: .milliseconds(1))
                        }
                        task.cancel()

                        await #expect(throws: Basic.Error.cancelled) {
                            _ = try await task.value
                        }
                    }
                }
            }
        }

    #endif
#endif
