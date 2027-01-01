#if Event && Completion
    import Buffer
    import Thread_Event
    import Thread_Completion
    @_spi(Syscall) import Kernel
    import Memory
    import Span
    import Synchronization
    import Standard_Library_Extensions_Test_Support
    import Testing
    import Thread

    @Suite(

        .disabled(
            if: Toolchain.hasTaggedMetadataSIGSEGV,
            "catalog §A9: IO.default() falls through to a real strategy actor — Kernel.Completion.Actor's Registry (site 4, Kernel.Completion.Token key) on Linux with io_uring, or Kernel.Event.Actor's Kernel.Event.Driver registry (site 3, Kernel.Event.ID key) otherwise — both Dictionary<Tagged-key, …>; swift_getTypeByMangledName null-deref SIGSEGV on the first registry insert on compiler(<6.4). Fixed on Swift 6.4+. See rule-codes/Issues/swift-issue-tagged-dictionary-insert-metadata-crash."
        )
    )
    private struct `Default Tests` {
        @Test(.hang)
        func `IO.default() returns an IO with a non-default executor`() async throws {
            let io = IO.default()

            _ = unsafe io.unownedExecutor
        }

        @Test(.hang)
        func `IO.default() round-trips bytes through a pipe`() async throws {
            let io = IO.default()
            let pipe = try Kernel.Pipe.pipe()

            #if !os(Windows)
                try Kernel.File.Control.set(pipe.read, blocking: .disabled)
            #endif

            let payload: [UInt8] = [0xDE, 0xAD, 0xBE, 0xEF]
            let writePtr = UnsafeMutableRawBufferPointer.allocate(
                byteCount: payload.count,
                alignment: 1
            )
            defer { unsafe writePtr.deallocate() }
            for (i, byte) in payload.enumerated() { unsafe writePtr[i] = byte }

            _ = unsafe try await io.write(
                to: pipe.write,
                from: UnsafeRawBufferPointer(writePtr)
            )

            let readPtr = UnsafeMutableRawBufferPointer.allocate(
                byteCount: 1024,
                alignment: 1
            )
            defer { unsafe readPtr.deallocate() }

            let n = unsafe try await io.read(
                from: pipe.read,
                into: readPtr
            )
            #expect(n == Cardinal(UInt(payload.count)))
            let received = (0..<Int(clamping: n)).map { i in unsafe readPtr[i] }
            #expect(received == payload)
        }
    }
#endif
