#if Event && Completion
    #if os(Linux)
        import Linux_Kernel
        import Memory
        import Testing

        @_spi(Syscall) @testable import Kernel
        @testable import Thread_Completion
        @testable import Thread_Event

        @Suite(.serialized, .enabled(if: Kernel.IO.Uring.isSupported, "the kernel refuses io_uring"))
        struct `Kernel.Lease Tests` {

            static let message: [Byte] = Array("lease".utf8).map { Byte($0) }

            static func bytes(of lease: borrowing Kernel.Lease) -> [Byte] {
                let span = lease.span
                var bytes: [Byte] = []
                for index in span.indices {
                    bytes.append(span[index])
                }
                return bytes
            }

            @concurrent
            static func release(
                _ first: consuming Kernel.Lease,
                _ second: consuming Kernel.Lease
            ) async {
                first.release()
                second.release()
            }

            static func write(_ bytes: [Byte], to descriptor: borrowing Kernel.Descriptor) throws {
                _ = try bytes.withUnsafeBytes { raw in
                    unsafe try Kernel.IO.Write.write(descriptor, from: raw)
                }
            }

            @Test(.timeLimit(.minutes(1)))
            func `a lease from the pool is filled, read and given back`() async throws {
                let actor = try Kernel.Completion.Actor()
                await actor.pool(count: 1, size: 4096)

                var lease = try await actor.lease(minimum: 16)
                #expect(lease.capacity == 4096)
                #expect(lease.count == 0)
                lease.fill { output in
                    for byte in Self.message { output.append(byte) }
                }
                #expect(Self.bytes(of: lease) == Self.message)
                let first = unsafe lease.base
                lease.release()

                let again = try await actor.lease(minimum: 16)
                #expect(unsafe again.base == first)
                again.release()
                await actor.shutdown()
            }

            @Test(.timeLimit(.minutes(1)))
            func `the kernel reads into a lease from the pool`() async throws {
                let actor = try Kernel.Completion.Actor()
                await actor.pool(count: 1, size: 4096)
                let pipe = try Kernel.Pipe.pipe()
                try Self.write(Self.message, to: pipe.write)

                var lease = try await actor.lease(minimum: 16)
                let count = try await actor.read(
                    into: &lease,
                    from: try Kernel.Descriptor.Duplicate.duplicate(pipe.read)
                )
                #expect(count == Cardinal(UInt(Self.message.count)))
                #expect(Self.bytes(of: lease) == Self.message)
                lease.release()
                await actor.shutdown()
            }

            @Test(.timeLimit(.minutes(1)))
            func `the kernel writes from a lease of the pool and of a registered slot`() async throws {
                let actor = try Kernel.Completion.Actor()
                await actor.pool(count: 1, size: 4096)
                try await actor.register(slots: 1, size: 4096)

                for registered in [false, true] {
                    let pipe = try Kernel.Pipe.pipe()
                    var lease = registered ? try await actor.lease(slot: 16) : try await actor.lease(minimum: 16)
                    lease.fill { output in
                        for byte in Self.message { output.append(byte) }
                    }
                    let count = try await actor.write(
                        from: lease,
                        to: try Kernel.Descriptor.Duplicate.duplicate(pipe.write)
                    )
                    lease.release()
                    #expect(count == Cardinal(UInt(Self.message.count)))

                    var back = [Byte](repeating: Byte(0), count: Self.message.count)
                    let read = try back.withUnsafeMutableBytes { raw in
                        unsafe try Kernel.IO.Read.read(pipe.read, into: raw)
                    }
                    #expect(read == Cardinal(UInt(Self.message.count)))
                    #expect(back == Self.message)
                }
                await actor.shutdown()
            }

            @Test(.timeLimit(.minutes(1)))
            func `a lease larger than the pool's buffers, or with no pool, is refused`() async throws {
                let actor = try Kernel.Completion.Actor()
                await #expect(throws: Kernel.Lease.Error.absent) {
                    _ = try await actor.lease(minimum: 16)
                }
                await actor.pool(count: 1, size: 64)
                await #expect(throws: Kernel.Lease.Error.size) {
                    _ = try await actor.lease(minimum: 65)
                }
                await actor.shutdown()
            }

            @Test(.timeLimit(.minutes(1)))
            func `a lease of a registered slot is filled, read and given back`() async throws {
                let actor = try Kernel.Completion.Actor()
                await #expect(throws: Kernel.Lease.Error.absent) {
                    _ = try await actor.lease(slot: 16)
                }
                try await actor.register(slots: 1, size: 4096)
                let pipe = try Kernel.Pipe.pipe()
                try Self.write(Self.message, to: pipe.write)

                do {
                    var lease = try await actor.lease(slot: 16)
                    await #expect(throws: Kernel.Lease.Error.exhausted) {
                        _ = try await actor.lease(slot: 16)
                    }
                    let count = try await actor.read(
                        into: &lease,
                        from: try Kernel.Descriptor.Duplicate.duplicate(pipe.read)
                    )
                    #expect(count == Cardinal(UInt(Self.message.count)))
                    #expect(Self.bytes(of: lease) == Self.message)
                }

                var again = try await actor.lease(slot: 16)
                again.fill { output in output.append(Self.message[0]) }
                #expect(Self.bytes(of: again) == [Self.message[0]])
            }

            @Test(.timeLimit(.minutes(1)))
            func `a lease of the buffer the kernel chose is read and given back`() async throws {
                let actor = try Kernel.Completion.Actor()
                try await actor.provide(group: .init(7), count: 1, size: 256)

                let listener = try Kernel.Socket.Create.create(domain: .inet, kind: .stream)
                try Kernel.Socket.Bind.bind(listener, address: Kernel.Socket.Address.IPv4.loopback(port: 0))
                try Kernel.Socket.Listen.listen(listener)
                let name = try Kernel.Socket.Name.local(listener)
                let port = try #require(name.address.ipv4?.port)
                let client = try Kernel.Socket.Create.create(domain: .inet, kind: .stream)
                try Kernel.Socket.Connect.connect(client, address: Kernel.Socket.Address.IPv4.loopback(port: port))
                let raw = try await actor.submit(
                    .accept,
                    descriptor: try Kernel.Descriptor.Duplicate.duplicate(listener)
                ) { event in event.result.value }
                let server = Kernel.Descriptor(_rawValue: try #require(raw))

                for _ in 0..<3 {
                    try Self.write(Self.message, to: client)
                    let lease = try await actor.receive(from: try Kernel.Descriptor.Duplicate.duplicate(server))
                    switch consume lease {
                    case .some(let lease):
                        #expect(lease.capacity == 256)
                        #expect(Self.bytes(of: lease) == Self.message)

                    case .none:
                        Issue.record("the kernel chose no buffer")
                    }
                }
            }

            @Test(.timeLimit(.minutes(1)))
            func `a lease given back on another task is used again`() async throws {
                let actor = try Kernel.Completion.Actor()
                await actor.pool(count: 1, size: 64)
                try await actor.register(slots: 1, size: 64)

                let pooled = try await actor.lease(minimum: 1)
                let slot = try await actor.lease(slot: 1)
                await Self.release(pooled, slot)

                try await actor.lease(minimum: 1).release()
                try await actor.lease(slot: 1).release()
                await actor.shutdown()
            }

            @Test(.timeLimit(.minutes(1)))
            func `shutdown does not wait for a lease that is out, and the lease stays usable`() async throws {
                let completion = try Kernel.Completion.Actor()
                await completion.pool(count: 1, size: 64)
                let events = try Kernel.Event.Actor()
                await events.pool(count: 1, size: 64)

                var first = try await completion.lease(minimum: 1)
                var second = try await events.lease(minimum: 1)
                await completion.shutdown()
                await events.shutdown()
                first.fill { output in output.append(Self.message[0]) }
                second.fill { output in output.append(Self.message[1]) }
                #expect(Self.bytes(of: first) == [Self.message[0]])
                #expect(Self.bytes(of: second) == [Self.message[1]])
                first.release()
                second.release()
                await #expect(throws: Kernel.Lease.Error.shutdown) {
                    _ = try await completion.lease(minimum: 1)
                }
                await #expect(throws: Kernel.Lease.Error.shutdown) {
                    _ = try await events.lease(minimum: 1)
                }
            }

            @Test(.timeLimit(.minutes(1)))
            func `an actor freed without shutdown, or given a second pool, frees its buffers`() async throws {
                do {
                    let completion = try Kernel.Completion.Actor()
                    await completion.pool(count: 2, size: 64)
                    try await completion.lease(minimum: 1).release()
                    await completion.pool(count: 2, size: 64)
                    try await completion.lease(minimum: 1).release()
                }
                do {
                    let events = try Kernel.Event.Actor()
                    await events.pool(count: 2, size: 64)
                    try await events.lease(minimum: 1).release()
                    await events.pool(count: 2, size: 64)
                    try await events.lease(minimum: 1).release()
                }
            }

            @Test(.timeLimit(.minutes(1)))
            func `a lease from the pool of the event loop is filled, read and given back`() async throws {
                let actor = try Kernel.Event.Actor()
                await #expect(throws: Kernel.Lease.Error.absent) {
                    _ = try await actor.lease(minimum: 16)
                }
                await actor.pool(count: 1, size: 4096)
                await #expect(throws: Kernel.Lease.Error.size) {
                    _ = try await actor.lease(minimum: 4097)
                }

                let first: UnsafeMutableRawPointer
                do {
                    var lease = try await actor.lease(minimum: 16)
                    #expect(lease.capacity == 4096)
                    lease.fill { output in
                        for byte in Self.message { output.append(byte) }
                    }
                    #expect(Self.bytes(of: lease) == Self.message)
                    unsafe first = lease.base
                }

                let again = try await actor.lease(minimum: 16)
                #expect(unsafe again.base == first)
                again.release()
                await actor.shutdown()
            }
        }

        #if !DEBUG
            import Linux_Kernel_Memory_Standard

            extension Kernel.Completion.Actor {

                func allocations(leases rounds: Int) async throws(Kernel.Lease.Error) -> Cardinal {
                    var calls: Cardinal = .zero
                    for _ in 0..<rounds {
                        let before = Linux.Memory.Allocation.Count.capture()
                        var pooled = try await lease(minimum: 16)
                        pooled.fill { output in output.append(Byte(1)) }
                        pooled.release()
                        var slot = try lease(slot: 16)
                        slot.fill { output in output.append(Byte(1)) }
                        slot.release()
                        let after = Linux.Memory.Allocation.Count.capture()
                        calls += after.calls.subtract.saturating(before.calls)
                    }
                    return calls
                }
            }

            extension Kernel.Completion.Actor {

                func allocations(reads rounds: Int) async throws -> Cardinal {
                    let first = try Kernel.Pipe.pipe()
                    let second = try Kernel.Pipe.pipe()
                    var calls: Cardinal = .zero
                    for round in 0..<rounds {
                        try `Kernel.Lease Tests`.write([Byte(1)], to: first.write)
                        let pooled = try Kernel.Descriptor.Duplicate.duplicate(first.read)
                        try `Kernel.Lease Tests`.write([Byte(1)], to: second.write)
                        let registered = try Kernel.Descriptor.Duplicate.duplicate(second.read)
                        let before = Linux.Memory.Allocation.Count.capture()
                        var lease = try await lease(minimum: 16)
                        let pooledCount = try await read(into: &lease, from: consume pooled)
                        lease.release()
                        var slot = try self.lease(slot: 16)
                        let slotCount = try await read(into: &slot, from: consume registered)
                        slot.release()
                        let after = Linux.Memory.Allocation.Count.capture()
                        precondition(pooledCount == Cardinal.one && slotCount == Cardinal.one, "round \(round) reads one byte twice")
                        calls += after.calls.subtract.saturating(before.calls)
                    }
                    return calls
                }
            }

            extension Kernel.Event.Actor {

                func allocations(leases rounds: Int) async throws(Kernel.Lease.Error) -> Cardinal {
                    var calls: Cardinal = .zero
                    for _ in 0..<rounds {
                        let before = Linux.Memory.Allocation.Count.capture()
                        var pooled = try await lease(minimum: 16)
                        pooled.fill { output in output.append(Byte(1)) }
                        pooled.release()
                        let after = Linux.Memory.Allocation.Count.capture()
                        calls += after.calls.subtract.saturating(before.calls)
                    }
                    return calls
                }
            }

            extension `Kernel.Lease Tests` {

                @Test(.timeLimit(.minutes(1)))
                func `a lease and its give-back allocate nothing`() async throws {
                    let actor = try Kernel.Completion.Actor()
                    await actor.pool(count: 2, size: 4096)
                    try await actor.register(slots: 2, size: 4096)

                    _ = try await actor.allocations(leases: 10)
                    let count = try await actor.allocations(leases: 1_000)
                    #expect(count == 0)
                    await actor.shutdown()
                }

                @Test(.timeLimit(.minutes(1)))
                func `a read into a lease allocates nothing on a task that prefers the loop's executor`() async throws {
                    let actor = try Kernel.Completion.Actor()
                    await actor.pool(count: 2, size: 4096)
                    try await actor.register(slots: 2, size: 4096)

                    let count = try await Task(executorPreference: actor.executor) {
                        _ = try await actor.allocations(reads: 10)
                        return try await actor.allocations(reads: 1_000)
                    }.value
                    #expect(count == 0)
                    await actor.shutdown()
                }

                @Test(.timeLimit(.minutes(1)))
                func `a lease of the event loop and its give-back allocate nothing`() async throws {
                    let actor = try Kernel.Event.Actor()
                    await actor.pool(count: 2, size: 4096)

                    _ = try await actor.allocations(leases: 10)
                    let count = try await actor.allocations(leases: 1_000)
                    #expect(count == 0)
                    await actor.shutdown()
                }
            }
        #endif
    #endif
#endif
