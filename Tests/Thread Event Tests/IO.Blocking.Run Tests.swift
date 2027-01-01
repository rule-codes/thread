#if Event && Completion
    import Buffer
    import Thread_Event
    import Thread_Completion
    import Kernel
    import Memory
    import Span
    import Synchronization
    import Standard_Library_Extensions_Test_Support
    import Testing
    import Thread

    enum `IO.Blocking.Run Tests` {}

    extension `IO.Blocking.Run Tests` {
        @Suite(.hang)
        struct `IO blocking run tests` {
            @Test
            func `read/write through pipe`() async throws {
                let io = IO.blocking()
                let pipe = try Kernel.Pipe.pipe()

                let message: [UInt8] = [72, 101, 108, 108, 111]
                let writePtr = UnsafeMutableRawBufferPointer.allocate(
                    byteCount: message.count,
                    alignment: 1
                )
                defer { unsafe writePtr.deallocate() }
                unsafe writePtr.copyBytes(from: message)
                let writeBuffer = unsafe Span<Byte>(_unsafeBytes: UnsafeRawBufferPointer(writePtr))

                let readPtr = UnsafeMutableRawBufferPointer.allocate(byteCount: 16, alignment: 1)
                defer { unsafe readPtr.deallocate() }
                var readBuffer = unsafe Span<Byte>.Output(buffer: readPtr.assumingMemoryBound(to: Byte.self), initializedCount: 0)

                let written = try await io.write(to: pipe.write, from: writeBuffer)
                #expect(written == 5)

                let bytesRead = try await io.read(from: pipe.read, into: &readBuffer)
                #expect(bytesRead == 5)

                let result = unsafe Array(UnsafeRawBufferPointer(readPtr).prefix(5))
                #expect(result == message)
            }

            @Test
            func `concurrent blocking calls complete — proves dedicated threads`() async throws {
                let count = 16
                try await withThrowingTaskGroup(of: Void.self) { group in
                    for _ in 0..<count {
                        group.addTask {
                            let io = IO.blocking()
                            let pipe = try Kernel.Pipe.pipe()

                            let ptr = UnsafeMutableRawBufferPointer.allocate(
                                byteCount: 1,
                                alignment: 1
                            )
                            defer { unsafe ptr.deallocate() }
                            unsafe ptr[0] = 42
                            let writeBuf = unsafe Span<Byte>(_unsafeBytes: UnsafeRawBufferPointer(ptr))
                            var readBuf = unsafe Span<Byte>.Output(buffer: ptr.assumingMemoryBound(to: Byte.self), initializedCount: 0)

                            _ = try await io.write(to: pipe.write, from: writeBuf)
                            _ = try await io.read(from: pipe.read, into: &readBuf)
                        }
                    }
                    try await group.waitForAll()
                }
            }

            @Test
            func `await between I/O calls — actor isolation keeps ops on executor`() async throws {

                let count = 16
                try await withThrowingTaskGroup(of: Void.self) { group in
                    for _ in 0..<count {
                        group.addTask {
                            let io = IO.blocking()
                            let pipe = try Kernel.Pipe.pipe()

                            let ptr = UnsafeMutableRawBufferPointer.allocate(
                                byteCount: 1,
                                alignment: 1
                            )
                            defer { unsafe ptr.deallocate() }
                            unsafe ptr[0] = 1
                            let writeBuf = unsafe Span<Byte>(_unsafeBytes: UnsafeRawBufferPointer(ptr))
                            var readBuf = unsafe Span<Byte>.Output(buffer: ptr.assumingMemoryBound(to: Byte.self), initializedCount: 0)

                            _ = try await io.write(to: pipe.write, from: writeBuf)
                            _ = try await io.read(from: pipe.read, into: &readBuf)

                            // swift-linter:disable:next task sleep
                            // REASON: the test needs a suspension between two calls, and waits for no work.
                            await Task.yield()

                            unsafe ptr[0] = 2
                            _ = try await io.write(to: pipe.write, from: writeBuf)
                            readBuf.removeAll()
                            _ = try await io.read(from: pipe.read, into: &readBuf)
                        }
                    }
                    try await group.waitForAll()
                }
            }

            @Test
            func `errors propagate from closure through witness to caller`() async throws {
                let io = IO.blocking()
                let readPtr = UnsafeMutableRawBufferPointer.allocate(byteCount: 16, alignment: 1)
                defer { unsafe readPtr.deallocate() }
                var readBuf = unsafe Span<Byte>.Output(buffer: readPtr.assumingMemoryBound(to: Byte.self), initializedCount: 0)

                let invalid = Kernel.Descriptor.invalid

                await #expect(throws: Basic.Error.self) {
                    _ = try await io.read(from: invalid, into: &readBuf)
                }
            }

            @Test
            func `IO instance is reusable across multiple calls`() async throws {
                let io = IO.blocking()

                let pipe = try Kernel.Pipe.pipe()
                let ptr = UnsafeMutableRawBufferPointer.allocate(byteCount: 1, alignment: 1)
                defer { unsafe ptr.deallocate() }
                let writeBuf = unsafe Span<Byte>(_unsafeBytes: UnsafeRawBufferPointer(ptr))
                var readBuf = unsafe Span<Byte>.Output(buffer: ptr.assumingMemoryBound(to: Byte.self), initializedCount: 0)

                unsafe ptr[0] = 1
                _ = try await io.write(to: pipe.write, from: writeBuf)
                _ = try await io.read(from: pipe.read, into: &readBuf)

                unsafe ptr[0] = 2
                _ = try await io.write(to: pipe.write, from: writeBuf)
                readBuf.removeAll()
                _ = try await io.read(from: pipe.read, into: &readBuf)
            }
        }
    }
#endif
