#if Event && Completion
    #if os(Linux)
        import Linux_Kernel
        import Testing

        @_spi(Syscall) @testable import Kernel
        @testable import Thread_Completion

        @Suite(.serialized, .enabled(if: Linux.Kernel.IO.Uring.isSupported, "the kernel refuses io_uring"))
        struct `Kernel.Completion.Actor.Series Tests` {

            final class Client: Sendable {

                let descriptor: POSIX.Kernel.Descriptor

                init(port: UInt16) throws {
                    let socket = try POSIX.Kernel.Socket.Create.create(domain: .inet, kind: .stream)
                    try POSIX.Kernel.Socket.Connect.connect(
                        socket,
                        address: POSIX.Kernel.Socket.Address.IPv4.loopback(port: port)
                    )
                    self.descriptor = socket
                }
            }

            static func listener() throws -> POSIX.Kernel.Descriptor {
                let listener = try POSIX.Kernel.Socket.Create.create(domain: .inet, kind: .stream)
                try POSIX.Kernel.Socket.Bind.bind(listener, address: POSIX.Kernel.Socket.Address.IPv4.loopback(port: 0))
                try POSIX.Kernel.Socket.Listen.listen(listener)
                return listener
            }

            static func port(of listener: borrowing POSIX.Kernel.Descriptor) throws -> UInt16 {
                try #require(try POSIX.Kernel.Socket.Name.local(listener).address.ipv4?.port)
            }

            @Test(.timeLimit(.minutes(1)))
            func `one multishot accept gives every connection, and a cancel ends the series`() async throws {
                let actor = try POSIX.Kernel.Completion.Actor()
                let listener = try Self.listener()
                let port = try Self.port(of: listener)
                let series = try await actor.start(.accept, on: listener)
                let submitted = await actor.submissions

                var clients: [Client] = []
                for _ in 0..<3 {
                    clients.append(try Client(port: port))
                    let event = try #require(try await actor.next(series))
                    #expect(event.flags.contains(.more))
                    let value = try #require(event.result.value)
                    _ = POSIX.Kernel.Descriptor(_rawValue: value)
                }
                #expect(await actor.submissions == submitted)

                await actor.cancel(series)
                await #expect(throws: POSIX.Kernel.Completion.Failure.cancelled) {
                    _ = try await actor.next(series)
                }
                #expect(series.isFinished)
                #expect(try await actor.next(series) == nil)
                clients.removeAll()
                _ = consume listener
            }

            @Test(.timeLimit(.minutes(1)))
            func `an abandoned series closes what it accepted and leaves no connection open`() async throws {
                let actor = try POSIX.Kernel.Completion.Actor()
                let listener = try Self.listener()
                let port = try Self.port(of: listener)
                let series = try await actor.start(.accept, on: listener)
                let client = try Client(port: port)
                await actor.abandon(series)
                _ = consume listener

                let buffer = UnsafeMutableRawBufferPointer.allocate(byteCount: 1, alignment: 1)
                defer { unsafe buffer.deallocate() }
                do throws(POSIX.Kernel.IO.Read.Error) {
                    let count = unsafe try POSIX.Kernel.IO.Read.read(client.descriptor, into: buffer)
                    #expect(count == 0, "the accepted end was closed, so the client reads end of stream")
                } catch {
                    #expect(error.code == .ECONNRESET, "the connection was never accepted, so closing the listener resets it")
                }
            }
        }
    #endif
#endif
