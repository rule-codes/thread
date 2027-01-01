#if Event && Completion
    import Kernel_Event

    #if !os(Windows)
        @_spi(Syscall) import Kernel
        import Standard_Library_Extensions_Test_Support
        import Testing

        @_spi(Testing) @testable import Thread_Event

        @Suite(.hang)
        struct `Kernel.Event.Actor.Waiting Tests` {

            @Test(.bug("https://github.com/rule-codes/Issues/issues/428"))
            func `a cancelled wait for another interest than read or write leaves no registration behind`() async throws {
                let controller = Kernel.Event.Fake.Controller()
                let actor = Kernel.Event.Actor(source: Kernel.Event.Fake.make(controller: controller))
                let pipe = try Kernel.Pipe.pipe()
                let descriptor = try Kernel.Descriptor.Duplicate.duplicate(pipe.read)
                let waiting = Task { () async -> Kernel.Event.Failure? in
                    do throws(Kernel.Event.Failure) {
                        try await actor.wait(on: descriptor, interest: .priority)
                        return nil
                    } catch { return error }
                }
                while await actor.registrations.isEmpty {
                    try await Task.sleep(for: .milliseconds(1))
                }
                waiting.cancel()

                #expect(await waiting.value == .left(.cancelled))
                #expect(await actor.registrations.isEmpty)
                await actor.shutdown()
            }

            @Test
            func `a delivered event is kept for the wait that follows it`() async throws {
                let controller = Kernel.Event.Fake.Controller()
                let actor = Kernel.Event.Actor(source: Kernel.Event.Fake.make(controller: controller))
                let pipe = try Kernel.Pipe.pipe()
                let registration = try await actor.register(lent: pipe.read)

                await actor.push(Kernel.Event(id: registration.id, interest: .read, flags: []))
                try await actor.wait(registration, for: .read)

                await actor.deregister(registration, lent: pipe.read)
                #expect(await actor.state.edges.isEmpty)
                await actor.shutdown()
            }

            @Test
            func `a registration waits until its descriptor is ready`() async throws {
                let controller = Kernel.Event.Fake.Controller()
                let actor = Kernel.Event.Actor(source: Kernel.Event.Fake.make(controller: controller))
                let pipe = try Kernel.Pipe.pipe()
                let registration = try await actor.register(Kernel.Descriptor.Duplicate.duplicate(pipe.read), for: .read)

                controller.pushEvent(Kernel.Event(id: registration.entry.id, interest: .read, flags: []))
                try await registration.wait(for: .read)

                await Kernel.Event.Registration.close(registration)
                await actor.shutdown()
            }

            @Test
            func `an event delivered before a registration's wait is kept for it`() async throws {
                let controller = Kernel.Event.Fake.Controller()
                let actor = Kernel.Event.Actor(source: Kernel.Event.Fake.make(controller: controller))
                let pipe = try Kernel.Pipe.pipe()
                let registration = try await actor.register(Kernel.Descriptor.Duplicate.duplicate(pipe.read), for: .read)

                await actor.push(Kernel.Event(id: registration.entry.id, interest: .read, flags: []))

                #expect(await actor.ended(of: registration, for: .read) == nil)
                await Kernel.Event.Registration.close(registration)
            }

            @Test
            func `the actor runs on its executor and counts the jobs that hop to it`() async throws {
                let actor = try Kernel.Event.Actor()
                _ = actor.hops
                await actor.pool(count: 1, size: 64)

                #expect(actor.hops >= 1)
                #expect(actor.executor.isIsolatingCurrentContext() != true)
                await actor.shutdown()
            }

            @Test
            func `a read that fails on a broken pipe says that the read end closed`() {
                #expect(Kernel.Event.Error(Kernel.IO.Read.Error.platform(.init(code: .EPIPE))) == .readClosed)
            }

            #if os(Linux)
                @Test
                func `waiting for the exit of a process id that is not valid says so`() async throws {
                    let actor = try Kernel.Event.Actor()

                    await #expect(throws: Kernel.Event.Failure.right(.platform(.EINVAL))) {
                        try await actor.wait(exit: .init(-1))
                    }
                    await actor.shutdown()
                }
            #endif
        }

        extension Kernel.Event.Actor {

            fileprivate func push(_ event: Kernel.Event) {
                deliver([event].span)
            }

            fileprivate func ended(
                of registration: Kernel.Event.Registration,
                for interest: Kernel.Event.Interest
            ) async -> Kernel.Event.Failure? {
                let waiting = Task.immediate { () async -> Kernel.Event.Failure? in
                    _ = self.phase
                    do throws(Kernel.Event.Failure) {
                        try await registration.wait(for: interest)
                        return nil
                    } catch { return error }
                }
                await shutdown()
                return await waiting.value
            }
        }
    #endif
#endif
