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
        struct `Kernel.Lease.Bounds Tests` {

            @Test
            func `a lease refuses to give up more bytes than it holds, and keeps them`() async throws {
                let actor = try Kernel.Event.Actor()
                await actor.pool(count: 1, size: 64)
                var lease = try await actor.lease(minimum: 16)
                `Kernel.Lease.Bytes Tests`.append("lease", to: &lease)

                for count in [Cardinal(6), Cardinal(UInt.max)] {
                    #expect(throws: Kernel.Lease.Error.size) { try lease.truncate(to: count) }
                    #expect(throws: Kernel.Lease.Error.size) { try lease.remove(first: count) }
                }
                #expect(`Kernel.Lease.Bytes Tests`.bytes(of: lease) == `Kernel.Lease.Bytes Tests`.bytes("lease"))

                try lease.truncate(to: Cardinal(5))
                try lease.remove(first: Cardinal(5))
                #expect(lease.count == 0)
                lease.release()
                await actor.shutdown()
            }

            @Test
            func `a lease is filled up to its capacity and no further`() async throws {
                let actor = try Kernel.Event.Actor()
                await actor.pool(count: 1, size: 64)
                var lease = try await actor.lease(minimum: 16)

                try lease.filled(64)
                #expect(lease.count == 64)
                #expect(throws: Kernel.Lease.Error.size) { try lease.filled(65) }
                #expect(throws: Kernel.Lease.Error.size) { try lease.filled(-1) }
                #expect(lease.count == 64)
                try lease.filled(0)
                #expect(lease.count == 0)
                lease.release()
                await actor.shutdown()
            }

            @Test
            func `a pool of buffers no address space holds is no pool`() async throws {
                let actor = try Kernel.Event.Actor()
                await actor.pool(count: 1, size: Memory.Address.Count(UInt(Int.max) + 1))

                await #expect(throws: Kernel.Lease.Error.absent) {
                    _ = try await actor.lease(minimum: 1)
                }
                await actor.shutdown()
            }

            @Test(arguments: [16, 17])
            func `a driver that reports more bytes than the lease holds is refused`(reported: Int32) async throws {
                let (actor, backend) = Kernel.Completion.Actor.fake()
                backend.reply = { Kernel.Completion.Event(token: $0.token, result: .init(rawValue: reported)) }
                await actor.pool(count: 1, size: 16)
                let pipe = try Kernel.Pipe.pipe()
                var lease = try await actor.lease(minimum: 16)

                let outcome: Result<Cardinal, Kernel.Completion.Failure>
                do throws(Kernel.Completion.Failure) {
                    outcome = .success(try await actor.read(into: &lease, from: pipe.underlying.first))
                } catch {
                    outcome = .failure(error)
                }

                #expect(outcome == (reported == 16 ? .success(16) : .failure(.kernel(.invalidSlot))))
                #expect(lease.count == (reported == 16 ? 16 : 0))
                lease.release()
                await actor.shutdown()
            }

            @Test
            func `a body that puts another span in the place of the lease's adds nothing`() async throws {
                let actor = try Kernel.Event.Actor()
                await actor.pool(count: 1, size: 64)
                var lease = try await actor.lease(minimum: 16)
                `Kernel.Lease.Bytes Tests`.append("lease", to: &lease)

                lease.append { output in
                    output.append(Byte(0x21))
                    output = OutputSpan()
                }

                #expect(`Kernel.Lease.Bytes Tests`.bytes(of: lease) == `Kernel.Lease.Bytes Tests`.bytes("lease"))
                lease.release()
                await actor.shutdown()
            }

            @Test
            func `a pool of no buffers is no pool`() async throws {
                let actor = try Kernel.Event.Actor()
                await actor.pool(count: 0, size: 64)
                await #expect(throws: Kernel.Lease.Error.absent) { _ = try await actor.lease(minimum: 1) }
                await actor.shutdown()
            }

            @Test
            func `a task that waits for a lease is told of its cancel and of the shutdown`() async throws {
                let actor = try Kernel.Event.Actor()
                await actor.pool(count: 1, size: 64)
                let held = try await actor.lease(minimum: 1)
                func lease() async -> Kernel.Lease.Error? {
                    do throws(Kernel.Lease.Error) {
                        _ = try await actor.lease(minimum: 1)
                        return nil
                    } catch { return error }
                }

                let cancelled = Task.immediate { await lease() }
                cancelled.cancel()
                #expect(await cancelled.value == .cancelled)

                let waiting = Task.immediate { await lease() }
                await actor.shutdown()
                #expect(await waiting.value == .shutdown)
                held.release()
            }

            @Test
            func `a task that waits for a lease of the event loop is told when another pool takes the place of its own`() async throws {
                let actor = try Kernel.Event.Actor()
                await actor.pool(count: 1, size: 64)
                let held = try await actor.lease(minimum: 1)
                let waiting = Task.immediate { () async -> Kernel.Lease.Error? in
                    do throws(Kernel.Lease.Error) {
                        _ = try await actor.lease(minimum: 1)
                        return nil
                    } catch { return error }
                }
                await actor.pool(count: 1, size: 64)
                held.release()
                #expect(await waiting.value == .shutdown)
                try await actor.lease(minimum: 1).release()
                await actor.shutdown()
            }

            #if os(Linux)
                @Test(.enabled(if: Kernel.IO.Uring.isSupported, "the kernel refuses io_uring"), arguments: [false, true])
                func `a task that waits for a lease of the completion loop is told of the shutdown and of another pool`(shutsDown: Bool) async throws {
                    let actor = try Kernel.Completion.Actor()
                    await actor.pool(count: 1, size: 64)
                    let held = try await actor.lease(minimum: 1)
                    let waiting = Task.immediate { () async -> Kernel.Lease.Error? in
                        do throws(Kernel.Lease.Error) {
                            _ = try await actor.lease(minimum: 1)
                            return nil
                        } catch { return error }
                    }
                    if shutsDown { await actor.shutdown() } else { await actor.pool(count: 1, size: 64) }
                    held.release()
                    #expect(await waiting.value == .shutdown)
                    await actor.shutdown()
                }

                @Test(.enabled(if: Kernel.IO.Uring.isSupported, "the kernel refuses io_uring"))
                func `an event that reports more bytes than a buffer holds gives no lease`() async throws {
                    let actor = try Kernel.Completion.Actor()
                    await #expect(throws: Kernel.Lease.Error.absent) {
                        _ = try await actor.lease(Kernel.Completion.Event(token: 1, result: .init(rawValue: 1), buffer: 0))
                    }
                    try await actor.provide(group: .init(7), count: 1, size: 256)
                    func event(_ count: Int32) -> Kernel.Completion.Event {
                        Kernel.Completion.Event(token: 1, result: .init(rawValue: count), buffer: 0)
                    }

                    await #expect(throws: Kernel.Lease.Error.kernel(.invalidSlot)) {
                        _ = try await actor.lease(event(257))
                    }
                    await #expect(throws: Kernel.Lease.Error.exhausted) {
                        _ = try await actor.lease(event(-105))
                    }
                    await #expect(throws: Kernel.Lease.Error.kernel(.invalidSlot)) {
                        _ = try await actor.lease(Kernel.Completion.Event(token: 1, result: .init(rawValue: 1), buffer: 1))
                    }
                    let none = try await actor.lease(Kernel.Completion.Event(token: 1, result: .init(rawValue: 1))) == nil
                    #expect(none)
                    switch try await actor.lease(event(256)) {
                    case .some(let whole): #expect(whole.count == 256)
                    case .none: Issue.record("a whole buffer gives a lease")
                    }
                    await actor.shutdown()
                }

                @Test(.enabled(if: Kernel.IO.Uring.isSupported, "the kernel refuses io_uring"))
                func `a lease of the buffer the kernel chose is written from where it lies`() async throws {
                    let actor = try Kernel.Completion.Actor()
                    try await actor.provide(group: .init(7), count: 1, size: 256)
                    let pair = try `Kernel.Completion.Actor.Send Tests`.pair()
                    let pipe = try Kernel.Pipe.pipe()
                    try `Kernel.Lease Tests`.write(`Kernel.Lease Tests`.message, to: pair.client)

                    let lease = try await actor.receive(from: try Kernel.Descriptor.Duplicate.duplicate(pair.server))
                    switch consume lease {
                    case .some(let lease):
                        #expect(try await actor.write(from: lease, to: pipe.underlying.second) == Cardinal(5))

                    case .none:
                        Issue.record("the kernel chose no buffer")
                    }
                    await actor.shutdown()
                }

                @Test(.enabled(if: Kernel.IO.Uring.isSupported, "the kernel refuses io_uring"))
                func `a second set of slots is refused, and a lease of the first goes back to it`() async throws {
                    let actor = try Kernel.Completion.Actor()
                    try await actor.register(slots: 1, size: 4096)
                    await #expect(throws: Kernel.Lease.Error.size) { _ = try await actor.lease(slot: 4097) }
                    let lease = try await actor.lease(slot: 4096)

                    await #expect(throws: Kernel.Completion.Error.platform(.EBUSY)) {
                        try await actor.register(slots: 1, size: 4096)
                    }

                    lease.release()
                    try await actor.lease(slot: 16).release()
                    await actor.shutdown()
                }

                @Test(.enabled(if: Kernel.IO.Uring.isSupported, "the kernel refuses io_uring"))
                func `a slot given back twice is free once`() async throws {
                    let actor = try Kernel.Completion.Actor()
                    try await actor.register(slots: 1, size: 4096)
                    let lease = try await actor.lease(slot: 16)
                    let slot = lease.slot
                    lease.release()

                    let home = await actor.state.home
                    home.free(try #require(slot))

                    let again = try await actor.lease(slot: 16)
                    await #expect(throws: Kernel.Lease.Error.exhausted) { _ = try await actor.lease(slot: 16) }
                    again.release()
                    await actor.shutdown()
                }
            #endif
        }
    #endif
#endif
