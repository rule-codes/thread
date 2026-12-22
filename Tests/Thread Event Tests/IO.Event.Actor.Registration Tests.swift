#if Event && Completion
    import Kernel_Event

    #if !os(Windows)
        @_spi(Syscall) import Kernel
        import Testing

        @testable import Thread_Event
        @testable import Thread_Completion

        extension Kernel.Event.Actor.`Edge Case` {

            @Test(.timeLimit(.minutes(1)))
            func `registering one descriptor twice gives two registrations`() async throws {
                let controller = Kernel.Event.Fake.Controller()
                let actor = Kernel.Event.Actor(source: Kernel.Event.Fake.make(controller: controller))
                let pipe = try Kernel.Pipe.pipe()

                let first = try await actor.register(Kernel.Descriptor.Duplicate.duplicate(pipe.read), interest: [.read, .write])
                let second = try await actor.register(Kernel.Descriptor.Duplicate.duplicate(pipe.read), interest: [.read, .write])

                #expect(first != second)
                #expect(await actor.registrations.count == 2)
                await actor.deregister(first)
                #expect(await actor.registrations.count == 1)
                await actor.shutdown()
            }

            @Test(.timeLimit(.minutes(1)))
            func `a wait on a descriptor leaves no registration behind`() async throws {
                let actor = try Kernel.Event.Actor()
                let pipe = try Kernel.Pipe.pipe()
                try Self.fill(pipe.write)

                try await actor.wait(on: pipe.read, interest: .read)

                #expect(await actor.registrations.isEmpty)
                #expect(await actor.state.edges.isEmpty)
                await actor.shutdown()
            }

            @Test(.timeLimit(.minutes(1)))
            func `a descriptor number that is used again waits on the new file`() async throws {
                let actor = try Kernel.Event.Actor()
                do {
                    let first = try Kernel.Pipe.pipe()
                    try Self.fill(first.write)
                    try await actor.wait(on: first.read, interest: .read)
                }
                let second = try Kernel.Pipe.pipe()
                try Self.fill(second.write)

                try await actor.wait(on: second.read, interest: .read)

                await actor.shutdown()
            }

            @Test(.timeLimit(.minutes(1)))
            func `an event that comes before the first wait is kept for it`() async throws {
                let controller = Kernel.Event.Fake.Controller()
                let actor = Kernel.Event.Actor(source: Kernel.Event.Fake.make(controller: controller))
                let pipe = try Kernel.Pipe.pipe()
                let id = try await actor.register(Kernel.Descriptor.Duplicate.duplicate(pipe.read), interest: .read)

                await actor.dispatch(Kernel.Event(id: id, interest: .read, flags: []))
                try await actor.wait(for: id, interest: .read)

                #expect(await actor.registrations[id]?.latched == [])
                await actor.deregister(id)
                await actor.shutdown()
            }

            private static func fill(_ descriptor: borrowing Kernel.Descriptor) throws(Kernel.IO.Write.Error) {
                let byte = UnsafeMutableRawBufferPointer.allocate(byteCount: 1, alignment: 1)
                defer { unsafe byte.deallocate() }
                unsafe byte[0] = 0x42
                _ = unsafe try Kernel.IO.Write.write(descriptor, from: UnsafeRawBufferPointer(byte))
            }
        }

        extension Kernel.Event.Actor {

            fileprivate func dispatch(_ event: Kernel.Event) {
                state.dispatch([event].span)
            }
        }
    #endif
#endif
