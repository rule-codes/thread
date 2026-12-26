#if Event && Completion
    import Kernel_Event

    #if !os(Windows)
        @_spi(Syscall) import Kernel
        import Synchronization
        import Testing

        @testable import Thread_Event

        extension Kernel.Event.Actor.`Edge Case` {

            @Test(.timeLimit(.minutes(1)))
            func `two tasks wait on one registration with one system call and no duplicate`() async throws {
                let controller = Kernel.Event.Fake.Controller()
                let actor = Kernel.Event.Actor(source: Kernel.Event.Fake.make(controller: controller))
                let pipe = try Kernel.Pipe.pipe()
                let descriptor = try Kernel.Descriptor.Duplicate.duplicate(pipe.read)
                let raw = descriptor._rawValue
                let before = controller.driverCalls()

                let registration = try await actor.register(descriptor, for: .read)
                let id = registration.entry.id
                let ready = Ready()
                let first = Task { try await Self.accept(on: registration, when: ready) }
                let second = Task { try await Self.accept(on: registration, when: ready) }
                while await actor.waiters(on: id) < 2 {
                    try await Task.sleep(for: .milliseconds(1))
                }
                ready.value.store(true, ordering: .releasing)
                controller.pushEvent(Kernel.Event(id: id, interest: .read, flags: []))
                try await first.value
                try await second.value

                #expect(controller.driverCalls() - before == 1)
                #expect(controller.registration(for: id)?.rawDescriptor == raw)
                #expect(registration.descriptor._rawValue == raw)
                await Kernel.Event.Registration.close(registration)
                await actor.shutdown()
            }

            @Test(.timeLimit(.minutes(1)))
            func `cancelling a registration ends every wait on it, now and later, and leaves its descriptor open`() async throws {
                let controller = Kernel.Event.Fake.Controller()
                let actor = Kernel.Event.Actor(source: Kernel.Event.Fake.make(controller: controller))
                let pipe = try Kernel.Pipe.pipe()
                let registration = try await actor.register(try Kernel.Descriptor.Duplicate.duplicate(pipe.read), for: .read)
                let id = registration.entry.id
                let never = Ready()
                let first = Task { try await Self.accept(on: registration, when: never) }
                let second = Task { try await registration.wait(for: .read) }
                while await actor.waiters(on: id) < 2 {
                    try await Task.sleep(for: .milliseconds(1))
                }

                registration.cancel()

                await #expect(throws: Kernel.Event.Failure.left(.cancelled)) { try await first.value }
                await #expect(throws: Kernel.Event.Failure.left(.cancelled)) { try await second.value }
                await #expect(throws: Kernel.Event.Failure.left(.cancelled)) { try await registration.wait(for: .read) }
                #expect(registration.isCancelled)
                let open = registration.descriptor.isValid
                #expect(open)
                await Kernel.Event.Registration.close(registration)
                await actor.shutdown()
            }
        }

        extension Kernel.Event.Actor.`Edge Case` {

            final class Ready: Sendable {
                let value = Atomic<Bool>(false)
            }

            static func accept(
                on registration: Kernel.Event.Registration,
                when ready: Ready
            ) async throws(Kernel.Event.Failure) {
                try await registration.perform(for: .read) { _ in ready.value.load(ordering: .acquiring) ? () : nil }
            }
        }

        extension Kernel.Event.Actor {

            fileprivate func waiters(on id: Kernel.Event.ID) -> Int {
                state.watched[id]?.waiters.count ?? 0
            }
        }
    #endif
#endif
