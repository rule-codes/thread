#if Event && Completion
    import Kernel_Event

    #if !os(Windows)
        @_spi(Syscall) import Kernel
        import Standard_Library_Extensions_Test_Support
        import Testing

        @testable import Thread_Event
        @testable import Thread_Completion

        @Suite(.serialized)
        enum `Kernel.Event.Actor.Edge Tests` {
            @Suite struct Unit {}
            @Suite struct Integration {}
        }

        extension Kernel.Event.Actor {

            func put(byte descriptor: borrowing Kernel.Descriptor) throws(Kernel.IO.Write.Error) {
                let byte = UnsafeMutableRawBufferPointer.allocate(byteCount: 1, alignment: 1)
                defer { unsafe byte.deallocate() }
                unsafe byte[0] = 0x42
                _ = unsafe try Kernel.IO.Write.write(descriptor, from: UnsafeRawBufferPointer(byte))
            }

            func take(byte descriptor: borrowing Kernel.Descriptor) throws(Kernel.IO.Read.Error) {
                let byte = UnsafeMutableRawBufferPointer.allocate(byteCount: 1, alignment: 1)
                defer { unsafe byte.deallocate() }
                _ = unsafe try Kernel.IO.Read.read(descriptor, into: byte)
            }

            func waitRead(_ id: Kernel.Event.ID) async throws(Kernel.Event.Failure) {
                let registration = Registration(id: id)
                try await wait(registration, for: .read)
            }
        }

        extension `Kernel.Event.Actor.Edge Tests`.Unit {

            @Test(.hang)
            func `a wait after the registration makes no driver call`() async throws {
                let controller = Kernel.Event.Fake.Controller()
                let actor = Kernel.Event.Actor(source: Kernel.Event.Fake.make(controller: controller))
                let pipe = try Kernel.Pipe.pipe()

                let registration = try await actor.register(lent: pipe.read)
                let before = controller.driverCalls()
                for _ in 0..<100 {
                    controller.pushEvent(Kernel.Event(id: registration.id, interest: .read))
                    try await actor.wait(registration, for: .read)
                }
                let calls = controller.driverCalls() - before

                #expect(calls == 0)
                #expect(controller.armCount() == 0)
                await actor.deregister(registration, lent: pipe.read)
                #expect(await actor.state.edges.isEmpty)
                await actor.shutdown()
            }

            @Test(.hang, .bug("https://github.com/rule-codes/Issues/issues/428"))
            func `an edge that comes before the wait is latched, once`() async throws {
                let controller = Kernel.Event.Fake.Controller()
                let actor = Kernel.Event.Actor(source: Kernel.Event.Fake.make(controller: controller))
                let pipe = try Kernel.Pipe.pipe()
                let registration = try await actor.register(lent: pipe.read)

                controller.pushEvent(Kernel.Event(id: registration.id, interest: [.read, .write]))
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

            @Test(.hang)
            func `one registration serves many reads of a pipe`() async throws {
                let actor = try Kernel.Event.Actor()
                let pipe = try Kernel.Pipe.pipe()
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

            @Test(.hang, .bug("https://github.com/rule-codes/Issues/issues/428"))
            func `a cancelled wait ends with cancelled and empties its slot`() async throws {
                let actor = try Kernel.Event.Actor()
                let pipe = try Kernel.Pipe.pipe()
                let registration = try await actor.register(lent: pipe.read)
                let id = registration.id

                let waiting = Task { try await actor.waitRead(id) }
                while await actor.state.edges[id]?.read.isWaiting != true {
                    try await Task.sleep(for: .milliseconds(1))
                }
                waiting.cancel()
                await #expect(throws: Kernel.Event.Failure.left(.cancelled)) { try await waiting.value }
                #expect(await actor.state.edges[id]?.read.isWaiting == false)

                try await actor.put(byte: pipe.write)
                try await actor.wait(registration, for: .read)

                await actor.deregister(registration, lent: pipe.read)
                await actor.shutdown()
            }

            @Test(.hang, .bug("https://github.com/rule-codes/Issues/issues/428"))
            func `deregister ends a waiter with deregistered`() async throws {
                let actor = try Kernel.Event.Actor()
                let pipe = try Kernel.Pipe.pipe()
                let registration = try await actor.register(lent: pipe.read)
                let id = registration.id

                let waiting = Task { try await actor.waitRead(id) }
                while await actor.state.edges[id]?.read.isWaiting != true {
                    try await Task.sleep(for: .milliseconds(1))
                }
                await actor.deregister(registration, lent: pipe.read)

                await #expect(throws: Kernel.Event.Failure.right(.deregistered)) { try await waiting.value }
                await actor.shutdown()
            }

            @Test(.hang, .bug("https://github.com/rule-codes/Issues/issues/428"))
            func `shutdown ends a waiter with shutdown`() async throws {
                let actor = try Kernel.Event.Actor()
                let pipe = try Kernel.Pipe.pipe()
                let registration = try await actor.register(lent: pipe.read)
                let id = registration.id

                let waiting = Task { try await actor.waitRead(id) }
                while await actor.state.edges[id]?.read.isWaiting != true {
                    try await Task.sleep(for: .milliseconds(1))
                }
                await actor.shutdown()

                await #expect(throws: Kernel.Event.Failure.left(.shutdown)) { try await waiting.value }
                await actor.deregister(registration, lent: pipe.read)
            }
        }

    #endif
#endif
