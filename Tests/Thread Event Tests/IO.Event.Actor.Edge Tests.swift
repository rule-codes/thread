#if Event && Completion
    #if !os(Windows)
        @_spi(Syscall) import Kernel
        import Testing

        @testable import Thread_Event
        @testable import Thread_Completion

        @Suite(.serialized)
        enum `Kernel.Event.Actor.Edge Tests` {
            @Suite struct Unit {}
            @Suite struct Integration {}
        }

        extension POSIX.Kernel.Event.Actor {

            func put(byte descriptor: borrowing POSIX.Kernel.Descriptor) throws(POSIX.Kernel.IO.Write.Error) {
                let byte = UnsafeMutableRawBufferPointer.allocate(byteCount: 1, alignment: 1)
                defer { unsafe byte.deallocate() }
                unsafe byte[0] = 0x42
                _ = unsafe try POSIX.Kernel.IO.Write.write(descriptor, from: UnsafeRawBufferPointer(byte))
            }

            func take(byte descriptor: borrowing POSIX.Kernel.Descriptor) throws(POSIX.Kernel.IO.Read.Error) {
                let byte = UnsafeMutableRawBufferPointer.allocate(byteCount: 1, alignment: 1)
                defer { unsafe byte.deallocate() }
                _ = unsafe try POSIX.Kernel.IO.Read.read(descriptor, into: byte)
            }

            func waitRead(_ id: POSIX.Kernel.Event.ID) async throws(POSIX.Kernel.Event.Failure) {
                let registration = Registration(id: id)
                try await wait(registration, for: .read)
            }
        }

        extension `Kernel.Event.Actor.Edge Tests`.Unit {

            @Test(.timeLimit(.minutes(1)))
            func `a wait after the registration makes no driver call`() async throws {
                let controller = POSIX.Kernel.Event.Fake.Controller()
                let actor = POSIX.Kernel.Event.Actor(source: POSIX.Kernel.Event.Fake.make(controller: controller))
                let pipe = try POSIX.Kernel.Pipe.pipe()

                let registration = try await actor.register(lent: pipe.read)
                let before = controller.driverCalls()
                for _ in 0..<100 {
                    controller.pushEvent(POSIX.Kernel.Event(id: registration.id, interest: .read))
                    try await actor.wait(registration, for: .read)
                }
                let calls = controller.driverCalls() - before

                #expect(calls == 0)
                #expect(controller.armCount() == 0)
                await actor.deregister(registration, lent: pipe.read)
                #expect(await actor.state.edges.isEmpty)
                await actor.shutdown()
            }

            @Test(.timeLimit(.minutes(1)))
            func `an edge that comes before the wait is latched, once`() async throws {
                let controller = POSIX.Kernel.Event.Fake.Controller()
                let actor = POSIX.Kernel.Event.Actor(source: POSIX.Kernel.Event.Fake.make(controller: controller))
                let pipe = try POSIX.Kernel.Pipe.pipe()
                let registration = try await actor.register(lent: pipe.read)

                controller.pushEvent(POSIX.Kernel.Event(id: registration.id, interest: [.read, .write]))
                while await actor.state.edges[registration.id]?.read.latched != true {
                    try await Task.sleep(for: .milliseconds(1))
                }
                #expect(await actor.state.edges[registration.id]?.write.latched == true)

                try await actor.wait(registration, for: .read)
                #expect(await actor.state.edges[registration.id]?.read.latched == false)
                try await actor.wait(registration, for: .write)

                await actor.deregister(registration, lent: pipe.read)
                await actor.shutdown()
            }
        }

        extension `Kernel.Event.Actor.Edge Tests`.Integration {

            @Test(.timeLimit(.minutes(1)))
            func `one registration serves many reads of a pipe`() async throws {
                let actor = try POSIX.Kernel.Event.Actor()
                let pipe = try POSIX.Kernel.Pipe.pipe()
                let registration = try await actor.register(lent: pipe.read)

                for _ in 0..<5 {
                    try await actor.put(byte: pipe.write)
                    try await actor.wait(registration, for: .read)
                    try await actor.take(byte: pipe.read)
                }

                await actor.deregister(registration, lent: pipe.read)
                #expect(await actor.state.edges.isEmpty)
                await actor.shutdown()
            }

            @Test(.timeLimit(.minutes(1)))
            func `a cancelled wait ends with cancelled and empties its slot`() async throws {
                let actor = try POSIX.Kernel.Event.Actor()
                let pipe = try POSIX.Kernel.Pipe.pipe()
                let registration = try await actor.register(lent: pipe.read)
                let id = registration.id

                let waiting = Task { try await actor.waitRead(id) }
                while await actor.state.edges[id]?.read.isWaiting != true {
                    try await Task.sleep(for: .milliseconds(1))
                }
                waiting.cancel()
                await #expect(throws: POSIX.Kernel.Event.Failure.left(.cancelled)) { try await waiting.value }
                #expect(await actor.state.edges[id]?.read.isWaiting == false)

                try await actor.put(byte: pipe.write)
                try await actor.wait(registration, for: .read)

                await actor.deregister(registration, lent: pipe.read)
                await actor.shutdown()
            }

            @Test(.timeLimit(.minutes(1)))
            func `deregister ends a waiter with deregistered`() async throws {
                let actor = try POSIX.Kernel.Event.Actor()
                let pipe = try POSIX.Kernel.Pipe.pipe()
                let registration = try await actor.register(lent: pipe.read)
                let id = registration.id

                let waiting = Task { try await actor.waitRead(id) }
                while await actor.state.edges[id]?.read.isWaiting != true {
                    try await Task.sleep(for: .milliseconds(1))
                }
                await actor.deregister(registration, lent: pipe.read)

                await #expect(throws: POSIX.Kernel.Event.Failure.right(.deregistered)) { try await waiting.value }
                await actor.shutdown()
            }

            @Test(.timeLimit(.minutes(1)))
            func `shutdown ends a waiter with shutdown`() async throws {
                let actor = try POSIX.Kernel.Event.Actor()
                let pipe = try POSIX.Kernel.Pipe.pipe()
                let registration = try await actor.register(lent: pipe.read)
                let id = registration.id

                let waiting = Task { try await actor.waitRead(id) }
                while await actor.state.edges[id]?.read.isWaiting != true {
                    try await Task.sleep(for: .milliseconds(1))
                }
                await actor.shutdown()

                await #expect(throws: POSIX.Kernel.Event.Failure.left(.shutdown)) { try await waiting.value }
                await actor.deregister(registration, lent: pipe.read)
            }
        }

    #endif
#endif
