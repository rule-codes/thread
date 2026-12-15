#if Event && Completion
    #if os(Linux)
        import Linux_Kernel
        import Memory
        import Testing

        @_spi(Syscall) @testable import Kernel
        @testable import Thread_Completion
        @testable import Thread_Event

        @Suite(.serialized, .enabled(if: Linux.Kernel.IO.Uring.isSupported, "the kernel refuses io_uring"))
        struct `Kernel.Completion.Actor.Send Tests` {

            struct Pair: ~Copyable {
                let client: POSIX.Kernel.Descriptor
                let server: POSIX.Kernel.Descriptor
            }

            static func pair() throws -> Pair {
                let listener = try POSIX.Kernel.Socket.Create.create(domain: .inet, kind: .stream)
                try POSIX.Kernel.Socket.Bind.bind(listener, address: POSIX.Kernel.Socket.Address.IPv4.loopback(port: 0))
                try POSIX.Kernel.Socket.Listen.listen(listener)
                let name = try POSIX.Kernel.Socket.Name.local(listener)
                let port = try #require(name.address.ipv4?.port)
                let client = try POSIX.Kernel.Socket.Create.create(domain: .inet, kind: .stream)
                try POSIX.Kernel.Socket.Connect.connect(client, address: POSIX.Kernel.Socket.Address.IPv4.loopback(port: port))
                let server = try POSIX.Kernel.Socket.Accept.accept(listener)
                return Pair(client: client, server: server.descriptor)
            }

            static func read(_ count: Int, from descriptor: borrowing POSIX.Kernel.Descriptor) throws -> [Byte] {
                var received = [Byte](repeating: Byte(0), count: count)
                var total = 0
                while total < count {
                    let start = total
                    let read = try received.withUnsafeMutableBytes { raw in
                        unsafe try POSIX.Kernel.IO.Read.read(
                            descriptor,
                            into: UnsafeMutableRawBufferPointer(rebasing: raw[start...])
                        )
                    }
                    guard read > 0 else { break }
                    total += Int(bitPattern: read)
                }
                return Array(received[..<total])
            }

            @Test(.timeLimit(.minutes(1)))
            func `a lease sent without a copy arrives, and comes back only after the notice`() async throws {
                let actor = try POSIX.Kernel.Completion.Actor()
                await actor.pool(count: 1, size: 65_536)
                let pair = try Self.pair()
                let message: [Byte] = (0..<65_536).map { Byte(UInt8(truncatingIfNeeded: $0 &* 7)) }

                var lease = try await actor.lease(minimum: 65_536)
                lease.fill { output in
                    for byte in message { output.append(byte) }
                }
                #expect(await actor.notices == 0)

                let event = try await actor.send(&lease, on: pair.client)

                #expect(await actor.notices == 1)
                #expect(event.result.value == 65_536)
                #expect(event.flags.contains(.more))
                #expect(lease.count == 65_536)
                #expect(try Self.read(65_536, from: pair.server) == message)
                lease.release()
                await actor.shutdown()
            }

            @Test(.timeLimit(.minutes(1)))
            func `a send the kernel refuses gives the lease back`() async throws {
                let actor = try POSIX.Kernel.Completion.Actor()
                await actor.pool(count: 1, size: 4096)
                let unconnected = try POSIX.Kernel.Socket.Create.create(domain: .inet, kind: .stream)

                var lease = try await actor.lease(minimum: 16)
                lease.fill { output in output.append(Byte(1)) }
                let event = try await actor.send(&lease, on: unconnected)

                #expect(event.result.isSuccess == false)
                #expect(lease.count == 1)
                lease.release()
                await actor.shutdown()
            }
        }
    #endif
#endif
