#if Event && Completion
    import Kernel_Event
    import Buffer
    import Memory
    import Synchronization
    import Thread
    #if !os(Windows)
        @_spi(Syscall) import Kernel
        import Testing

        @testable import Thread_Event
        @testable import Thread_Completion

        extension Kernel.Event.Fake {
            @Suite(

                .disabled(
                    if: Toolchain.hasTaggedMetadataSIGSEGV,
                    "catalog §A9: Tagged<Kernel.Event> registry key forces the institute __Dictionary/__HashIndexed metadata; swift_getTypeByMangledName null-deref SIGSEGV at Driver.init insert on compiler(<6.4). Fixed on Swift 6.4+. See rule-codes/Issues/swift-issue-tagged-dictionary-insert-metadata-crash."
                )
            )
            struct `Test` {

                @Test(.timeLimit(.minutes(1)))
                func `register creates valid ID and stores mapping`() throws {
                    let controller = Kernel.Event.Fake.Controller()
                    let source = Kernel.Event.Fake.make(controller: controller)

                    let id = try source.register(
                        descriptor: Kernel.Descriptor(_rawValue: -42),
                        interest: .read
                    )

                    let registration = controller.registration(for: id)
                    #expect(registration != nil)
                    #expect(registration?.rawDescriptor == -42)
                    #expect(registration?.interest == .read)
                }

                @Test(.timeLimit(.minutes(1)))
                func `register with multiple interests stores all`() throws {
                    let controller = Kernel.Event.Fake.Controller()
                    let source = Kernel.Event.Fake.make(controller: controller)

                    let id = try source.register(
                        descriptor: Kernel.Descriptor(_rawValue: -10),
                        interest: [.read, .write]
                    )

                    let registration = controller.registration(for: id)
                    #expect(registration?.interest.contains(.read) == true)
                    #expect(registration?.interest.contains(.write) == true)
                }

                @Test(.timeLimit(.minutes(1)))
                func `register generates unique IDs`() throws {
                    let controller = Kernel.Event.Fake.Controller()
                    let source = Kernel.Event.Fake.make(controller: controller)

                    let id1 = try source.register(
                        descriptor: Kernel.Descriptor(_rawValue: -1),
                        interest: .read
                    )
                    let id2 = try source.register(
                        descriptor: Kernel.Descriptor(_rawValue: -2),
                        interest: .read
                    )
                    let id3 = try source.register(
                        descriptor: Kernel.Descriptor(_rawValue: -3),
                        interest: .read
                    )

                    #expect(id1 != id2)
                    #expect(id2 != id3)
                    #expect(id1 != id3)
                }

                @Test(.timeLimit(.minutes(1)))
                func `modify updates interest correctly`() throws {
                    let controller = Kernel.Event.Fake.Controller()
                    let source = Kernel.Event.Fake.make(controller: controller)

                    let id = try source.register(
                        descriptor: Kernel.Descriptor(_rawValue: -42),
                        interest: .read
                    )
                    try source.modify(id: id, interest: .write)

                    let registration = controller.registration(for: id)
                    #expect(registration?.interest == .write)
                }

                @Test(.timeLimit(.minutes(1)))
                func `modify can add interests`() throws {
                    let controller = Kernel.Event.Fake.Controller()
                    let source = Kernel.Event.Fake.make(controller: controller)

                    let id = try source.register(
                        descriptor: Kernel.Descriptor(_rawValue: -42),
                        interest: .read
                    )
                    try source.modify(id: id, interest: [.read, .write])

                    let registration = controller.registration(for: id)
                    #expect(registration?.interest.contains(.read) == true)
                    #expect(registration?.interest.contains(.write) == true)
                }

                @Test(.timeLimit(.minutes(1)))
                func `modify can remove interests`() throws {
                    let controller = Kernel.Event.Fake.Controller()
                    let source = Kernel.Event.Fake.make(controller: controller)

                    let id = try source.register(
                        descriptor: Kernel.Descriptor(_rawValue: -42),
                        interest: [.read, .write]
                    )
                    try source.modify(id: id, interest: .read)

                    let registration = controller.registration(for: id)
                    #expect(registration?.interest == .read)
                }

                @Test(.timeLimit(.minutes(1)))
                func `modify on unregistered ID throws notRegistered`() throws {
                    let controller = Kernel.Event.Fake.Controller()
                    let source = Kernel.Event.Fake.make(controller: controller)

                    let fakeID = Kernel.Event.ID(UInt(999))

                    #expect(throws: Kernel.Event.Driver.Error.notRegistered) {
                        try source.modify(id: fakeID, interest: .write)
                    }
                }

                @Test(.timeLimit(.minutes(1)))
                func `deregister removes registration`() throws {
                    let controller = Kernel.Event.Fake.Controller()
                    let source = Kernel.Event.Fake.make(controller: controller)

                    let id = try source.register(
                        descriptor: Kernel.Descriptor(_rawValue: -42),
                        interest: .read
                    )
                    #expect(controller.isRegistered(id) == true)

                    try source.deregister(id: id)
                    #expect(controller.isRegistered(id) == false)
                }

                @Test(.timeLimit(.minutes(1)))
                func `deregister is idempotent`() throws {
                    let controller = Kernel.Event.Fake.Controller()
                    let source = Kernel.Event.Fake.make(controller: controller)

                    let id = try source.register(
                        descriptor: Kernel.Descriptor(_rawValue: -42),
                        interest: .read
                    )
                    try source.deregister(id: id)
                    try source.deregister(id: id)

                    #expect(controller.isRegistered(id) == false)
                }

                @Test(.timeLimit(.minutes(1)))
                func `deregister on never-registered ID succeeds`() throws {
                    let controller = Kernel.Event.Fake.Controller()
                    let source = Kernel.Event.Fake.make(controller: controller)

                    let fakeID = Kernel.Event.ID(UInt(999))
                    try source.deregister(id: fakeID)
                }

                @Test(.timeLimit(.minutes(1)))
                func `poll drops events for deregistered IDs`() throws {
                    let controller = Kernel.Event.Fake.Controller()
                    let source = Kernel.Event.Fake.make(controller: controller)

                    let id = try source.register(
                        descriptor: Kernel.Descriptor(_rawValue: -42),
                        interest: .read
                    )

                    controller.pushEvent(Kernel.Event(id: id, interest: .read, flags: []))
                    try source.deregister(id: id)

                    var buffer: [Kernel.Event] = .init(repeating: .empty, count: 10)
                    let count = try source.poll(deadline: nil, into: &buffer)
                    #expect(count == 0)
                }

                @Test(.timeLimit(.minutes(1)))
                func `poll returns events for registered IDs`() throws {
                    let controller = Kernel.Event.Fake.Controller()
                    let source = Kernel.Event.Fake.make(controller: controller)

                    let id = try source.register(
                        descriptor: Kernel.Descriptor(_rawValue: -42),
                        interest: .read
                    )

                    controller.pushEvent(Kernel.Event(id: id, interest: .read, flags: []))

                    var buffer: [Kernel.Event] = .init(repeating: .empty, count: 10)
                    let count = try source.poll(deadline: nil, into: &buffer)
                    #expect(count == 1)
                    #expect(buffer[0].id == id)
                    #expect(buffer[0].interest == .read)
                }

                @Test(.timeLimit(.minutes(1)))
                func `poll returns multiple events in order`() throws {
                    let controller = Kernel.Event.Fake.Controller()
                    let source = Kernel.Event.Fake.make(controller: controller)

                    let id1 = try source.register(
                        descriptor: Kernel.Descriptor(_rawValue: -1),
                        interest: .read
                    )
                    let id2 = try source.register(
                        descriptor: Kernel.Descriptor(_rawValue: -2),
                        interest: .write
                    )

                    controller.pushEvents([
                        Kernel.Event(id: id1, interest: .read, flags: []),
                        Kernel.Event(id: id2, interest: .write, flags: []),
                    ])

                    var buffer: [Kernel.Event] = .init(repeating: .empty, count: 10)
                    let count = try source.poll(deadline: nil, into: &buffer)
                    #expect(count == 2)
                    #expect(buffer[0].id == id1)
                    #expect(buffer[1].id == id2)
                }

                @Test(.timeLimit(.minutes(1)))
                func `wakeup causes poll to return immediately`() throws {
                    let controller = Kernel.Event.Fake.Controller()
                    let source = Kernel.Event.Fake.make(controller: controller)
                    let wakeup = source.wakeup

                    wakeup.wake()

                    var buffer: [Kernel.Event] = .init(repeating: .empty, count: 10)
                    let count = try source.poll(deadline: nil, into: &buffer)
                    #expect(count == 0)
                }

                @Test(.timeLimit(.minutes(1)))
                func `close cleans up state`() throws {
                    let controller = Kernel.Event.Fake.Controller()
                    let source = Kernel.Event.Fake.make(controller: controller)
                    _ = try source.register(descriptor: Kernel.Descriptor(_rawValue: -42), interest: .read)

                    source.close()

                }

                @Test(.timeLimit(.minutes(1)))
                func `simulated shutdown rejects new registrations`() throws {
                    let controller = Kernel.Event.Fake.Controller()
                    let source = Kernel.Event.Fake.make(controller: controller)

                    controller.simulateShutdown()

                    #expect(throws: Kernel.Event.Driver.Error.self) {
                        try source.register(descriptor: Kernel.Descriptor(_rawValue: -42), interest: .read)
                    }
                }

                @Test(.timeLimit(.minutes(1)))
                func `simulated shutdown rejects modify`() throws {
                    let controller = Kernel.Event.Fake.Controller()
                    let source = Kernel.Event.Fake.make(controller: controller)
                    let id = try source.register(
                        descriptor: Kernel.Descriptor(_rawValue: -42),
                        interest: .read
                    )

                    controller.simulateShutdown()

                    #expect(throws: Kernel.Event.Driver.Error.self) {
                        try source.modify(id: id, interest: .write)
                    }
                }
            }
        }

        extension Kernel.Event {

            static var empty: Kernel.Event {
                Kernel.Event(id: Kernel.Event.ID(UInt(0)), interest: [], flags: [])
            }
        }

    #endif
#endif
