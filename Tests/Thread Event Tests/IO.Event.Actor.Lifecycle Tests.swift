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

        extension Kernel.Event.Actor {
            @Suite
            struct `Edge Case` {}
        }

        extension Kernel.Event.Actor.`Edge Case` {

            private enum Sink {
                // SAFETY: tests run in parallel and each appends to the one list that keeps its actor alive.
                static let actors = Mutex<[Kernel.Event.Actor]>([])

                static func retain(_ actor: Kernel.Event.Actor) {
                    actors.withLock { $0.append(actor) }
                }
            }

            @Test(.timeLimit(.minutes(1)))
            func `fatal poll error: actor leaves running and register fails fast`() async throws {
                let controller = Kernel.Event.Fake.Controller()
                let actor = Kernel.Event.Actor(source: Kernel.Event.Fake.make(controller: controller))
                Sink.retain(actor)

                controller.failNextPoll(with: .invalidDescriptor)

                while await actor.phase == .running {
                    try await Task.sleep(for: .milliseconds(1))
                }

                let pipe = try Kernel.Pipe.pipe()
                await #expect(throws: Kernel.Event.Failure.left(.shutdown)) {
                    _ = try await actor.register(Kernel.Descriptor.Duplicate.duplicate(pipe.read), interest: [.read, .write])
                }
            }

            @Test(.timeLimit(.minutes(1)))
            func `fatal poll error: wait fails fast instead of hanging`() async throws {
                let controller = Kernel.Event.Fake.Controller()
                let actor = Kernel.Event.Actor(source: Kernel.Event.Fake.make(controller: controller))
                Sink.retain(actor)

                controller.failNextPoll(with: .invalidDescriptor)
                while await actor.phase == .running {
                    try await Task.sleep(for: .milliseconds(1))
                }

                let waiter = Task { () async -> Kernel.Event.Failure? in
                    do throws(Kernel.Event.Failure) {
                        try await actor.wait(for: Kernel.Event.ID(UInt(0)), interest: .read)
                        return nil
                    } catch {
                        return error
                    }
                }
                let watchdog = Task {
                    do { try await Task.sleep(for: .seconds(2)) } catch {}
                    waiter.cancel()
                }
                let failure = await waiter.value
                watchdog.cancel()
                #expect(failure == .left(.shutdown))
            }

            @Test(.timeLimit(.minutes(1)))
            func `explicit repeated shutdown rejects register and wait`() async throws {
                let controller = Kernel.Event.Fake.Controller()
                let actor = Kernel.Event.Actor(source: Kernel.Event.Fake.make(controller: controller))
                Sink.retain(actor)

                await actor.shutdown()
                await actor.shutdown()

                let state = await actor.phase
                #expect(state == .shuttingDown)
                let pipe = try Kernel.Pipe.pipe()
                await #expect(throws: Kernel.Event.Failure.left(.shutdown)) {
                    _ = try await actor.register(Kernel.Descriptor.Duplicate.duplicate(pipe.read), interest: [.read, .write])
                }
                await #expect(throws: Kernel.Event.Failure.left(.shutdown)) {
                    try await actor.wait(for: Kernel.Event.ID(UInt(0)), interest: .read)
                }
            }

            #if compiler(>=6.4)
                @Test(.timeLimit(.minutes(1)))
                func `arm failure propagates typed error and rolls back sender`() async throws {
                    let controller = Kernel.Event.Fake.Controller()
                    let actor = Kernel.Event.Actor(source: Kernel.Event.Fake.make(controller: controller))
                    let pipe = try Kernel.Pipe.pipe()
                    let id = try await actor.register(Kernel.Descriptor.Duplicate.duplicate(pipe.read), interest: [.read, .write])
                    controller.failNextArm(with: .invalidDescriptor)

                    let failure: Kernel.Event.Failure?
                    do throws(Kernel.Event.Failure) {
                        try await actor.wait(for: id, interest: .read)
                        failure = nil
                    } catch {
                        failure = error
                    }

                    #expect(failure == .right(.invalidDescriptor))
                    #expect(controller.armCount() == 1)
                    #expect(await actor.registrations[id]?.senders.read.isEmpty == true)
                    await actor.shutdown()
                }

                @Test(.timeLimit(.minutes(1)))
                func `cancelled wait removes only its sender and preserves a same-interest survivor`()
                    async throws
                {
                    let controller = Kernel.Event.Fake.Controller()
                    let actor = Kernel.Event.Actor(source: Kernel.Event.Fake.make(controller: controller))
                    let pipe = try Kernel.Pipe.pipe()
                    let id = try await actor.register(Kernel.Descriptor.Duplicate.duplicate(pipe.read), interest: [.read, .write])
                    let cancelled = Task { () async -> Kernel.Event.Failure? in
                        do throws(Kernel.Event.Failure) {
                            try await actor.wait(for: id, interest: .read)
                            return nil
                        } catch {
                            return error
                        }
                    }
                    while controller.armCount() < 1 {
                        try await Task.sleep(for: .milliseconds(1))
                    }
                    let survivor = Task { () async -> Kernel.Event.Failure? in
                        do throws(Kernel.Event.Failure) {
                            try await actor.wait(for: id, interest: .read)
                            return nil
                        } catch {
                            return error
                        }
                    }
                    while controller.armCount() < 2 {
                        try await Task.sleep(for: .milliseconds(1))
                    }

                    cancelled.cancel()
                    let cancelledFailure = await cancelled.value
                    #expect(await actor.registrations[id]?.senders.read.count == 1)
                    controller.pushEvent(Kernel.Event(id: id, interest: .read, flags: []))
                    let survivorFailure = await survivor.value

                    #expect(cancelledFailure == .left(.cancelled))
                    #expect(survivorFailure == nil)
                    await actor.shutdown()
                }

                @Test(.timeLimit(.minutes(1)))
                func `deregister ends a pending wait with deregistered`() async throws {
                    let controller = Kernel.Event.Fake.Controller()
                    let actor = Kernel.Event.Actor(source: Kernel.Event.Fake.make(controller: controller))
                    let pipe = try Kernel.Pipe.pipe()
                    let id = try await actor.register(Kernel.Descriptor.Duplicate.duplicate(pipe.read), interest: [.read, .write])
                    let waiter = Task { () async -> Kernel.Event.Failure? in
                        do throws(Kernel.Event.Failure) {
                            try await actor.wait(for: id, interest: .read)
                            return nil
                        } catch {
                            return error
                        }
                    }
                    while controller.armCount() < 1 {
                        try await Task.sleep(for: .milliseconds(1))
                    }

                    await actor.deregister(id)
                    let failure = await waiter.value

                    #expect(failure == .right(.deregistered))
                    await actor.shutdown()
                }

                @Test(.timeLimit(.minutes(1)))
                func `cancellation racing dispatch completes exactly once`() async throws {
                    let controller = Kernel.Event.Fake.Controller()
                    let actor = Kernel.Event.Actor(source: Kernel.Event.Fake.make(controller: controller))
                    let pipe = try Kernel.Pipe.pipe()
                    let id = try await actor.register(Kernel.Descriptor.Duplicate.duplicate(pipe.read), interest: [.read, .write])
                    let waiter = Task { () async -> Kernel.Event.Failure? in
                        do throws(Kernel.Event.Failure) {
                            try await actor.wait(for: id, interest: .read)
                            return nil
                        } catch {
                            return error
                        }
                    }
                    while controller.armCount() < 1 {
                        try await Task.sleep(for: .milliseconds(1))
                    }

                    controller.pushEvent(Kernel.Event(id: id, interest: .read, flags: []))
                    waiter.cancel()
                    let failure = await waiter.value

                    #expect(failure == nil || failure == .left(.cancelled))
                    await actor.shutdown()
                }

                @Test(.timeLimit(.minutes(1)))
                func `cancellation racing shutdown closes waiter and clears tables`() async throws {
                    let controller = Kernel.Event.Fake.Controller()
                    let actor = Kernel.Event.Actor(source: Kernel.Event.Fake.make(controller: controller))
                    let pipe = try Kernel.Pipe.pipe()
                    let id = try await actor.register(Kernel.Descriptor.Duplicate.duplicate(pipe.read), interest: [.read, .write])
                    let waiter = Task { () async -> Kernel.Event.Failure? in
                        do throws(Kernel.Event.Failure) {
                            try await actor.wait(for: id, interest: .read)
                            return nil
                        } catch {
                            return error
                        }
                    }
                    while controller.armCount() < 1 {
                        try await Task.sleep(for: .milliseconds(1))
                    }

                    waiter.cancel()
                    await actor.shutdown()
                    let failure = await waiter.value

                    #expect(failure == .left(.cancelled) || failure == .left(.shutdown))
                    let state = await actor.phase
                    #expect(state == .shuttingDown)
                }
            #endif
        }

    #endif
#endif
