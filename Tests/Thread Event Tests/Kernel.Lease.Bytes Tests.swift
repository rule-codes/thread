#if Event && Completion
    #if !os(Windows)
        import Memory
        import Testing

        @_spi(Syscall) @testable import Kernel
        @testable import Thread_Completion
        @testable import Thread_Event

        #if os(Linux)
            import Linux_Kernel
        #endif

        @Suite
        struct `Kernel.Lease.Bytes Tests` {

            enum Change: CaseIterable {
                case edit
                case append
                case interrupt
                case complete
                case shorten
                case advance
                case empty
            }

            struct Interruption: Swift.Error, Equatable {}

            static func bytes(_ text: String) -> [Byte] { text.utf8.map { Byte($0) } }

            static func bytes(of lease: borrowing Kernel.Lease) -> [Byte] {
                let span = lease.span
                return span.indices.map { span[$0] }
            }

            static func append(_ text: String, to lease: inout Kernel.Lease) {
                lease.append { output in
                    for byte in Self.bytes(text) { output.append(byte) }
                }
            }

            static func apply(_ change: Change, to lease: inout Kernel.Lease) throws {
                #expect(bytes(of: lease) == bytes("lease"))
                #expect(lease.freeCapacity == lease.capacity - 5)
                switch change {
                case .edit:
                    var span = lease.mutableSpan
                    for index in span.indices { span[index] = Byte(span[index].underlying ^ 0x20) }
                    #expect(bytes(of: lease) == bytes("LEASE"))

                case .append:
                    append(" of", to: &lease)
                    append(" bytes", to: &lease)
                    #expect(bytes(of: lease) == bytes("lease of bytes"))
                    #expect(lease.freeCapacity == lease.capacity - 14)

                case .interrupt:
                    #expect(throws: Interruption()) {
                        try lease.append { output throws(Interruption) in
                            output.append(Byte(0x21))
                            output.append(Byte(0x3F))
                            throw Interruption()
                        }
                    }
                    #expect(bytes(of: lease) == bytes("lease!?"))

                case .complete:
                    lease.append { output in
                        while !output.isFull { output.append(Byte(0x2E)) }
                    }
                    #expect(lease.count == lease.capacity)
                    #expect(lease.freeCapacity == 0)
                    var room = -1
                    lease.append { output in room = output.freeCapacity }
                    #expect(room == 0)
                    #expect(lease.count == lease.capacity)
                    #expect(Array(bytes(of: lease).prefix(6)) == bytes("lease."))

                case .shorten:
                    try lease.truncate(to: Cardinal(3))
                    #expect(bytes(of: lease) == bytes("lea"))
                    append("d", to: &lease)
                    #expect(bytes(of: lease) == bytes("lead"))

                case .advance:
                    let start = unsafe lease.first
                    try lease.remove(first: Cardinal(2))
                    #expect(unsafe lease.first == start + 2)
                    #expect(bytes(of: lease) == bytes("ase"))
                    #expect(lease.freeCapacity == lease.capacity - 3)
                    var span = lease.mutableSpan
                    span[0] = Byte(0x75)
                    append("s", to: &lease)
                    #expect(unsafe lease.first == lease.base)
                    #expect(bytes(of: lease) == bytes("uses"))
                    try lease.remove(first: Cardinal.one)
                    lease.fill { output in output.append(Byte(0x21)) }
                    #expect(bytes(of: lease) == bytes("!"))

                case .empty:
                    try lease.remove(first: Cardinal(5))
                    #expect(lease.count == 0)
                    #expect(lease.freeCapacity == lease.capacity)
                    append("new", to: &lease)
                    #expect(bytes(of: lease) == bytes("new"))
                }
            }

            @Test(arguments: Change.allCases)
            func `a lease of the pool is changed where it lies and goes back`(_ change: Change) async throws {
                let actor = try Kernel.Event.Actor()
                await actor.pool(count: 1, size: 64)
                var lease = try await actor.lease(minimum: 16)
                let base = unsafe lease.base
                Self.append("lease", to: &lease)
                try Self.apply(change, to: &lease)
                lease.release()

                let again = try await actor.lease(minimum: 16)
                #expect(unsafe again.base == base)
                #expect(again.count == 0)
                again.release()
                await actor.shutdown()
            }

            #if os(Linux)
                static func write(_ bytes: [Byte], to descriptor: borrowing Kernel.Descriptor) throws {
                    _ = try bytes.withUnsafeBytes { raw in
                        unsafe try Kernel.IO.Write.write(descriptor, from: raw)
                    }
                }

                static func read(from descriptor: borrowing Kernel.Descriptor) throws -> [Byte] {
                    var bytes = [Byte](repeating: Byte(0), count: 64)
                    let count = try bytes.withUnsafeMutableBytes { raw in
                        unsafe try Kernel.IO.Read.read(descriptor, into: raw)
                    }
                    return Array(bytes.prefix(Int(bitPattern: count)))
                }

                @Test(
                    .enabled(if: Kernel.IO.Uring.isSupported, "the kernel refuses io_uring"),
                    arguments: Change.allCases
                )
                func `a lease of a registered slot is changed where it lies and goes back once`(_ change: Change) async throws {
                    let actor = try Kernel.Completion.Actor()
                    try await actor.register(slots: 1, size: 4096)
                    var lease = try await actor.lease(slot: 16)
                    Self.append("lease", to: &lease)
                    try Self.apply(change, to: &lease)
                    lease.release()

                    let again = try await actor.lease(slot: 16)
                    await #expect(throws: Kernel.Lease.Error.exhausted) {
                        _ = try await actor.lease(slot: 16)
                    }
                    again.release()
                    await actor.shutdown()
                }

                @Test(.enabled(if: Kernel.IO.Uring.isSupported, "the kernel refuses io_uring"))
                func `a lease of the buffer the kernel chose is changed where it lies and goes back`() async throws {
                    let actor = try Kernel.Completion.Actor()
                    try await actor.provide(group: .init(7), count: 1, size: 256)
                    let pair = try `Kernel.Completion.Actor.Send Tests`.pair()

                    for change in Change.allCases {
                        try Self.write(Self.bytes("lease"), to: pair.client)
                        let lease = try await actor.receive(from: try Kernel.Descriptor.Duplicate.duplicate(pair.server))
                        switch consume lease {
                        case .some(var lease): try Self.apply(change, to: &lease)
                        case .none: Issue.record("the kernel chose no buffer")
                        }
                    }
                    await actor.shutdown()
                }

                @Test(
                    .enabled(if: Kernel.IO.Uring.isSupported, "the kernel refuses io_uring"),
                    arguments: [false, true]
                )
                func `the kernel writes what is left after the front is removed, and reads over the whole`(
                    registered: Bool
                ) async throws {
                    let actor = try Kernel.Completion.Actor()
                    await actor.pool(count: 1, size: 4096)
                    try await actor.register(slots: 1, size: 4096)
                    let pipe = try Kernel.Pipe.pipe()
                    var lease = registered ? try await actor.lease(slot: 16) : try await actor.lease(minimum: 16)
                    Self.append("lease", to: &lease)
                    try lease.remove(first: Cardinal(2))

                    let written = try await actor.write(
                        from: lease,
                        to: try Kernel.Descriptor.Duplicate.duplicate(pipe.write)
                    )
                    #expect(written == Cardinal(3))
                    #expect(try Self.read(from: pipe.read) == Self.bytes("ase"))

                    try Self.write(Self.bytes("again"), to: pipe.write)
                    _ = try await actor.read(
                        into: &lease,
                        from: try Kernel.Descriptor.Duplicate.duplicate(pipe.read)
                    )
                    #expect(Self.bytes(of: lease) == Self.bytes("again"))
                    lease.release()
                    await actor.shutdown()
                }

                @Test(.enabled(if: Kernel.IO.Uring.isSupported, "the kernel refuses io_uring"))
                func `a send without a copy sends what is left after the front is removed`() async throws {
                    let actor = try Kernel.Completion.Actor()
                    await actor.pool(count: 1, size: 64)
                    let pair = try `Kernel.Completion.Actor.Send Tests`.pair()
                    var lease = try await actor.lease(minimum: 16)
                    Self.append("lease", to: &lease)
                    try lease.remove(first: Cardinal(2))

                    let event = try await actor.send(&lease, on: pair.client)

                    #expect(event.result.value == 3)
                    #expect(try Self.read(from: pair.server) == Self.bytes("ase"))
                    lease.release()
                    await actor.shutdown()
                }
            #endif
        }
    #endif
#endif
