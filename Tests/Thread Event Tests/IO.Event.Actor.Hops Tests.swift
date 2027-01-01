#if Event && Completion
    #if !os(Windows) && !DEBUG
        @_spi(Syscall) import Kernel
        import Kernel_Event
        import Standard_Library_Extensions_Test_Support
        import Testing

        @testable import Thread_Event
        @testable import Thread_Completion

        extension Kernel.Event.Actor {

            func put(_ descriptor: borrowing Kernel.Descriptor) throws(Kernel.IO.Write.Error) {
                let byte = UnsafeMutableRawBufferPointer.allocate(byteCount: 1, alignment: 1)
                defer { unsafe byte.deallocate() }
                unsafe byte[0] = 0x42
                _ = unsafe try Kernel.IO.Write.write(descriptor, from: UnsafeRawBufferPointer(byte))
            }

            func take(_ descriptor: borrowing Kernel.Descriptor) throws(Kernel.IO.Read.Error) {
                let byte = UnsafeMutableRawBufferPointer.allocate(byteCount: 1, alignment: 1)
                defer { unsafe byte.deallocate() }
                _ = unsafe try Kernel.IO.Read.read(descriptor, into: byte)
            }

            func rounds(
                _ count: Int,
                write: borrowing Kernel.Descriptor,
                read: borrowing Kernel.Descriptor
            ) throws(Kernel.IO.Write.Error) {
                for _ in 0..<count {
                    try put(write)
                    do throws(Kernel.IO.Read.Error) { try take(read) } catch { return }
                }
            }
        }

        extension Kernel.Event.Actor {
            @Suite(.serialized)
            struct Performance {}
        }

        extension Kernel.Event.Actor.Performance {

            @Test(.hang)
            func `a pipe round is a hop per operation, and the lent form is one hop`() async throws {
                let actor = try Kernel.Event.Actor()
                let pipe = try Kernel.Pipe.pipe()
                let rounds = 20_000

                let before = actor.hops
                for _ in 0..<rounds {
                    try await actor.put(pipe.write)
                    try await actor.take(pipe.read)
                }
                let perOperation = actor.hops.subtract.saturating(before)

                let middle = actor.hops
                try await actor.rounds(rounds, write: pipe.write, read: pipe.read)
                let lent = actor.hops.subtract.saturating(middle)

                #expect(lent <= 1)
                #expect(perOperation > 1)
                #expect(perOperation <= Cardinal(UInt(rounds)))
                await actor.shutdown()
            }
        }
    #endif
#endif
