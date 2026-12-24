#if Event && Completion
    #if os(Windows)
        import Kernel
        import Kernel_Completion
        import Kernel_Test_Support
        import Memory
        import Microsoft_Windows_32_Kernel_Socket
        import Testing
        import Thread_Completion

        @Suite
        struct `Kernel.Completion.Actor.Port Tests` {
            typealias Socket = Microsoft.Windows32.Kernel.Socket

            static func bytes(_ text: Swift.String) -> [Byte] { text.utf8.map { Byte($0) } }

            static func bytes(of lease: borrowing Kernel.Lease) -> [Byte] {
                let span = lease.span
                return span.indices.map { span[$0] }
            }

            static func open(_ path: borrowing Path.Borrowed) throws -> Kernel.Descriptor {
                try Kernel.File.Open.open(
                    path: path,
                    mode: .readWrite,
                    permissions: .standard,
                    options: [.create, .truncate, .overlapped]
                )
            }

            static func moved(_ event: Kernel.Completion.Event) throws(Kernel.Completion.Failure) -> Int32 {
                if let error = event.result.failure { throw Kernel.Completion.Failure(error) }
                return event.result.rawValue
            }

            @Test
            func `an operation completes on the actor and is counted`() async throws {
                let actor = try Kernel.Completion.Actor()
                let value = try await actor.submit(.noOperation) { $0.result.value }
                #expect(value == 0)
                #expect(await actor.submissions == Cardinal.one)
                #expect(actor.executor.isIsolatingCurrentContext() != true)
                await actor.shutdown()
                await #expect(throws: Kernel.Completion.Failure.shutdown) {
                    try await actor.submit(.noOperation) { _ in }
                }
            }

            @Test
            func `a lease is written to a file and read back, and a read at its end gives no bytes`() async throws {
                let actor = try Kernel.Completion.Actor()
                await actor.pool(count: 1, size: 64)
                let name = Kernel.Temporary.path(prefix: "thread-completion")
                let file = try Path.scope(name) { path in try Self.open(path) }
                try await actor.attach(file)

                var lease = try await actor.lease(minimum: 16)
                lease.fill { output in
                    for byte in Self.bytes("lease") { output.append(byte) }
                }
                let written = try await actor.write(
                    from: lease,
                    to: try Kernel.Descriptor.Duplicate.duplicate(file),
                    offset: 0
                )
                #expect(written == Cardinal(5))

                let read = try await actor.read(
                    into: &lease,
                    from: try Kernel.Descriptor.Duplicate.duplicate(file),
                    offset: 2
                )
                #expect(read == Cardinal(3))
                #expect(Self.bytes(of: lease) == Self.bytes("ase"))

                let end = try await actor.read(
                    into: &lease,
                    from: try Kernel.Descriptor.Duplicate.duplicate(file),
                    offset: 5
                )
                #expect(end == Cardinal.zero)
                lease.release()
                await actor.shutdown()
                try Path.scope(name) { path in try Kernel.File.Delete.delete(path) }
            }

            @Test
            func `sockets accept, connect, send and receive on the actor`() async throws {
                try Socket.startup()
                defer { Socket.cleanup() }
                let actor = try Kernel.Completion.Actor()

                let listener = Held(try Socket.Overlapped.create(family: .inet, type: .stream, protocol: .tcp))
                try Socket.bind(listener.socket, address: .loopback())
                try Socket.listen(listener.socket, backlog: .small)
                let bound = try Socket.localAddress(listener.socket)
                try await actor.attach(listener.socket)

                let client = try Socket.Overlapped.create(family: .inet, type: .stream, protocol: .tcp)
                try Socket.bind(client, address: .loopback())
                try await actor.attach(client)

                let accepting = Task {
                    try await actor.submit(.accept(family: .inet), on: listener.socket) {
                        event throws(Kernel.Completion.Failure) in
                        _ = try Self.moved(event)
                        return event.token
                    }
                }
                _ = try await actor.submit(.connect(address: bound), on: client, mapEvent: Self.moved)
                let token = try await accepting.value
                guard let server = await actor.accepted(token) else {
                    Issue.record("the accept gave no socket")
                    return
                }

                await actor.pool(count: 1, size: 64)
                var lease = try await actor.lease(minimum: 16)
                lease.fill { output in
                    for byte in Self.bytes("ping") { output.append(byte) }
                }
                let address = lease.span.withUnsafeBufferPointer { unsafe Memory.Address($0.baseAddress!) }
                let sent = try await actor.submit(.send(address: address, length: 4), on: client, mapEvent: Self.moved)
                #expect(sent == 4)
                lease.fill { output in
                    for _ in 0..<4 { output.append(Byte(0)) }
                }
                let received = try await actor.submit(.receive(address: address, length: 16), on: server, mapEvent: Self.moved)
                #expect(received == 4)
                #expect(Self.bytes(of: lease) == Self.bytes("ping"))
                lease.release()
                await actor.shutdown()
            }

            @Test
            func `a cancelled task and a shutdown end a receive that waits`() async throws {
                try Socket.startup()
                defer { Socket.cleanup() }
                let actor = try Kernel.Completion.Actor()
                let first = Held(try Socket.Overlapped.create(family: .inet, type: .datagram, protocol: .udp))
                try Socket.bind(first.socket, address: .loopback())
                try await actor.attach(first.socket)

                let cancelled = Self.receive(on: actor, first)
                while await actor.submissions < Cardinal.one { await Task.yield() }
                cancelled.cancel()
                #expect(await cancelled.value == .cancelled)

                let before = await actor.submissions
                let stopped = Self.receive(on: actor, first)
                while await actor.submissions == before { await Task.yield() }
                await actor.shutdown()
                #expect(await stopped.value == .shutdown)
            }

            static func receive(on actor: Kernel.Completion.Actor, _ held: Held) -> Task<Kernel.Completion.Failure?, Never> {
                Task { () async -> Kernel.Completion.Failure? in
                    let buffer = UnsafeMutableRawBufferPointer.allocate(byteCount: 8, alignment: 1)
                    defer { unsafe buffer.deallocate() }
                    let address = unsafe Memory.Address(buffer.baseAddress!)
                    do throws(Kernel.Completion.Failure) {
                        _ = try await actor.submit(.receive(address: address, length: 8), on: held.socket, mapEvent: Self.moved)
                        return nil
                    } catch {
                        return error
                    }
                }
            }

            final class Held: Sendable {
                let socket: Kernel.Socket.Descriptor
                init(_ socket: consuming Kernel.Socket.Descriptor) { self.socket = socket }
            }
        }
    #endif
#endif
