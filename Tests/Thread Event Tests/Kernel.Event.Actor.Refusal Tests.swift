#if Event && Completion
    import Kernel_Event

    #if !os(Windows)
        @_spi(Syscall) import Kernel
        import Kernel_Test_Support
        import Testing
        import Thread

        @testable import Thread_Event

        @Suite
        struct `Kernel.Event.Actor.Refusal Tests` {

            static func make() -> (actor: Kernel.Event.Actor, controller: Kernel.Event.Fake.Controller) {
                let controller = Kernel.Event.Fake.Controller()
                return (Kernel.Event.Actor(source: Kernel.Event.Fake.make(controller: controller)), controller)
            }

            static func failure(
                _ body: () async throws(Kernel.Event.Failure) -> Void
            ) async -> Kernel.Event.Failure? {
                do throws(Kernel.Event.Failure) {
                    try await body()
                    return nil
                } catch { return error }
            }

            @Test
            func `an actor that was shut down refuses every registration and every wait`() async throws {
                let (actor, _) = Self.make()
                let pipe = try Kernel.Pipe.pipe()
                let edge = try await actor.register(lent: pipe.read)
                let registration = try await actor.register(try Kernel.Descriptor.Duplicate.duplicate(pipe.read), for: .read)
                let spare = try Kernel.Descriptor.Duplicate.duplicate(pipe.read)
                await actor.shutdown()

                #expect(await Self.failure { () async throws(Kernel.Event.Failure) in _ = try await actor.register(lent: pipe.read) } == .left(.shutdown))
                #expect(await Self.failure { () async throws(Kernel.Event.Failure) in try await actor.wait(on: pipe.read, interest: .priority) } == .left(.shutdown))
                #expect(await Self.failure { () async throws(Kernel.Event.Failure) in try await actor.wait(edge, for: .read) } == .left(.shutdown))
                #expect(await Self.failure { () async throws(Kernel.Event.Failure) in try await actor.wait(edge, for: [.read, .write]) } == .left(.shutdown))
                #expect(await Self.failure { () async throws(Kernel.Event.Failure) in try await registration.wait(for: .read) } == .left(.shutdown))
                #expect(await Self.failure { () async throws(Kernel.Event.Failure) in try await registration.perform(for: .read) { _ in nil } } == .left(.shutdown))
                do throws(Kernel.Event.Failure) {
                    _ = try await actor.register(spare, for: .read)
                    Issue.record("a shut down actor took a descriptor")
                } catch { #expect(error == .left(.shutdown)) }
                await actor.deregister(edge, lent: pipe.read)
            }

            @Test
            func `an actor whose last reference goes lets its executor go too`() {
                weak var executor: Thread.Executor.Polling?
                do {
                    let (actor, _) = Self.make()
                    executor = actor.executor
                    withExtendedLifetime(actor) {}
                }
                #expect(executor == nil)
            }

            @Test
            func `an actor whose last reference goes has closed its driver by then`() {
                for _ in 0..<100 {
                    let driver: Kernel.Event.Fake.Controller
                    do {
                        let (actor, controller) = Self.make()
                        driver = controller
                        withExtendedLifetime(actor) {}
                    }
                    #expect(driver.state.withLock { $0.isClosed })
                }
            }

            @Test
            func `a registration that ends is taken from the driver too`() async throws {
                let (actor, controller) = Self.make()
                let pipe = try Kernel.Pipe.pipe()
                let owned = try await actor.register(try Kernel.Descriptor.Duplicate.duplicate(pipe.read), interest: .read)
                let lent = try await actor.register(lent: pipe.read, interest: .read)
                let held = try await actor.register(try Kernel.Descriptor.Duplicate.duplicate(pipe.read), for: .read)
                #expect(controller.registrations().count == 3)

                await actor.deregister(owned)
                #expect(!controller.isRegistered(owned))
                await actor.deregister(lent, lent: pipe.read)
                #expect(!controller.isRegistered(lent))
                await Kernel.Event.Registration.close(consume held)
                #expect(controller.registrations().isEmpty)
                await actor.shutdown()
            }

            @Test
            func `a registration let go after a shutdown is freed with its descriptor`() async throws {
                let (actor, _) = Self.make()
                let pipe = try Kernel.Pipe.pipe()
                weak var entry: Kernel.Event.Registration.Entry?
                do {
                    let registration = try await actor.register(try Kernel.Descriptor.Duplicate.duplicate(pipe.read), for: .read)
                    entry = registration.entry
                    await actor.shutdown()
                }
                #expect(entry == nil)
            }

            @Test
            func `a registration the driver refuses says why, and leaves nothing behind`() async throws {
                let (actor, controller) = Self.make()
                let pipe = try Kernel.Pipe.pipe()
                let spare = try Kernel.Descriptor.Duplicate.duplicate(pipe.read)
                let owned = try Kernel.Descriptor.Duplicate.duplicate(pipe.read)
                controller.simulateShutdown()

                #expect(await Self.failure { () async throws(Kernel.Event.Failure) in _ = try await actor.register(lent: pipe.read) } == .right(.invalidDescriptor))
                #expect(await Self.failure { () async throws(Kernel.Event.Failure) in try await actor.wait(on: pipe.read, interest: .priority) } == .right(.invalidDescriptor))
                do throws(Kernel.Event.Failure) {
                    _ = try await actor.register(spare, for: .read)
                    Issue.record("the driver's refusal was lost")
                } catch { #expect(error == .right(.invalidDescriptor)) }
                do throws(Kernel.Event.Failure) {
                    _ = try await actor.register(owned, interest: .read)
                    Issue.record("the driver's refusal was lost")
                } catch { #expect(error == .right(.invalidDescriptor)) }

                #expect(await actor.registrations.isEmpty)
                #expect(await actor.state.edges.isEmpty)
                #expect(await actor.state.watched.isEmpty)
                await actor.shutdown()
            }

            @Test
            func `a registration ends also when the driver refuses to let it go, and ending it again does nothing`() async throws {
                let (actor, controller) = Self.make()
                let pipe = try Kernel.Pipe.pipe()
                let edge = try await actor.register(lent: pipe.read)
                let id = edge.id
                let owned = try await actor.register(try Kernel.Descriptor.Duplicate.duplicate(pipe.read), interest: .read)
                let lent = try await actor.register(lent: pipe.read, interest: .read)
                controller.simulateShutdown()

                await actor.deregister(edge, lent: pipe.read)
                await actor.deregister(owned)
                await actor.deregister(lent, lent: pipe.read)
                #expect(await actor.registrations.isEmpty)
                #expect(await actor.state.edges.isEmpty)

                let calls = controller.driverCalls()
                await actor.deregister(.init(id: id), lent: pipe.read)
                await actor.deregister(owned)
                await actor.deregister(lent, lent: pipe.read)
                #expect(controller.driverCalls() == calls)
                await actor.shutdown()
            }

            @Test
            func `a descriptor that is not open cannot be registered`() async throws {
                let (actor, _) = Self.make()
                do throws(Kernel.Event.Failure) {
                    _ = try await actor.register(Kernel.Descriptor.invalid, for: .read)
                    Issue.record("a closed descriptor was registered")
                } catch { #expect(error == .right(.invalidDescriptor) || error == .right(.platform(.EBADF))) }
                await actor.shutdown()
            }

            @Test
            func `a wait on an edge registration tells each misuse apart`() async throws {
                let (actor, _) = Self.make()
                let pipe = try Kernel.Pipe.pipe()
                let edge = try await actor.register(lent: pipe.read)
                let id = edge.id

                #expect(await Self.failure { () async throws(Kernel.Event.Failure) in try await actor.wait(edge, for: [.read, .write]) } == .right(.platform(.EINVAL)))
                #expect(await Self.failure { () async throws(Kernel.Event.Failure) in try await actor.wait(.init(id: Kernel.Event.ID(UInt(9999))), for: .read) } == .right(.notRegistered))

                let first = Task.immediate { await Self.failure { () async throws(Kernel.Event.Failure) in try await actor.wait(.init(id: id), for: .read) } }
                _ = await actor.phase
                #expect(await Self.failure { () async throws(Kernel.Event.Failure) in try await actor.wait(edge, for: .read) } == .right(.alreadyRegistered))
                let cancelled = Task { () async -> Kernel.Event.Failure? in
                    unsafe withUnsafeCurrentTask { unsafe $0?.cancel() }
                    return await Self.failure { () async throws(Kernel.Event.Failure) in try await actor.wait(.init(id: id), for: .write) }
                }
                #expect(await cancelled.value == .left(.cancelled))

                await actor.deregister(edge, lent: pipe.read)
                #expect(await first.value == .right(.deregistered))
                await actor.shutdown()
            }

            @Test
            func `an event that ends a wait does not end the next one`() async throws {
                let (actor, _) = Self.make()
                let pipe = try Kernel.Pipe.pipe()
                let edge = try await actor.register(lent: pipe.read)
                let id = edge.id
                func wait() -> Task<Kernel.Event.Failure?, Never> {
                    Task.immediate { await Self.failure { () async throws(Kernel.Event.Failure) in try await actor.wait(.init(id: id), for: .write) } }
                }

                let first = wait()
                _ = await actor.phase
                await actor.push(Kernel.Event(id: id, interest: .write, flags: []))
                #expect(await first.value == nil)

                let second = wait()
                _ = await actor.phase
                await actor.deregister(edge, lent: pipe.read)
                #expect(await second.value == .right(.deregistered))
                await actor.shutdown()
            }

            @Test(arguments: [Kernel.Event.Interest.read, .write])
            func `a cancelled wait on a descriptor that is not ready says so`(_ interest: Kernel.Event.Interest) async throws {
                let (actor, _) = Self.make()
                let pipe = Held(try Kernel.Pipe.pipe())
                let waiting = Task.immediate { await Self.failure { () async throws(Kernel.Event.Failure) in try await actor.wait(on: pipe.ends.read, interest: interest) } }
                _ = await actor.phase
                waiting.cancel()
                #expect(await waiting.value == .left(.cancelled))
                await actor.shutdown()
            }

            @Test
            func `an event is kept for one later wait of its own interest, and only when no wait took it`() async throws {
                let (actor, _) = Self.make()
                let pipe = try Kernel.Pipe.pipe()
                let registration = try await actor.register(try Kernel.Descriptor.Duplicate.duplicate(pipe.read), for: .read)
                let id = registration.entry.id
                let waits = [Kernel.Event.Interest.read, .priority].map { interest in
                    Task.immediate { await Self.failure { () async throws(Kernel.Event.Failure) in try await registration.wait(for: interest) } }
                }
                _ = await actor.phase

                await actor.push(Kernel.Event(id: id, interest: [.read, .priority], flags: []))
                for wait in waits { #expect(await wait.value == nil) }
                #expect(await actor.state.watched[id]?.latched == [])

                await actor.push(Kernel.Event(id: id, interest: .read, flags: []))
                #expect(await actor.state.watched[id]?.latched == .read)
                try await registration.wait(for: .read)
                #expect(await actor.state.watched[id]?.latched == [])

                await Kernel.Event.Registration.close(registration)
                await actor.shutdown()
            }

            @Test
            func `a wait for another interest than read or write ends with its event, and with a shutdown`() async throws {
                let (actor, controller) = Self.make()
                let pipe = Held(try Kernel.Pipe.pipe())
                let ready = Task.immediate { await Self.failure { () async throws(Kernel.Event.Failure) in try await actor.wait(on: pipe.ends.read, interest: .priority) } }
                _ = await actor.phase
                let id = try #require(await actor.registrations.keys.first)
                controller.pushEvent(Kernel.Event(id: id, interest: .priority, flags: []))
                #expect(await ready.value == nil)
                #expect(await actor.registrations.isEmpty)

                let ended = Task.immediate { await Self.failure { () async throws(Kernel.Event.Failure) in try await actor.wait(on: pipe.ends.read, interest: .priority) } }
                _ = await actor.phase
                await actor.shutdown()
                #expect(await ended.value == .left(.shutdown))
            }

            @Test
            func `a cancelled wait on a registration frees it for the next one`() async throws {
                let (actor, controller) = Self.make()
                let pipe = Held(try Kernel.Pipe.pipe())
                let edge = try await actor.register(lent: pipe.ends.read)
                let id = edge.id
                let first = Task.immediate { await Self.failure { () async throws(Kernel.Event.Failure) in try await actor.wait(.init(id: id), for: .read) } }
                _ = await actor.phase
                first.cancel()
                #expect(await first.value == .left(.cancelled))

                let second = Task.immediate { await Self.failure { () async throws(Kernel.Event.Failure) in try await actor.wait(.init(id: id), for: .read) } }
                _ = await actor.phase
                let stale = await actor.state.edges[id]?.read.token
                _ = await actor.state.modify(id) { $0.read.cancel(token: (stale ?? 0) - 1) }
                #expect(await actor.state.edges[id]?.read.isWaiting == true)
                controller.pushEvent(Kernel.Event(id: id, interest: .read, flags: []))
                #expect(await second.value == nil)

                _ = await actor.state.modify(id) { $0.read.cancel(token: stale ?? 0) }
                #expect(await actor.state.edges[id]?.read.isWaiting == false)
                await actor.deregister(edge, lent: pipe.ends.read)
                await actor.shutdown()
            }

            @Test
            func `a cancelled registration refuses an attempt, and is cancelled once`() async throws {
                let (actor, _) = Self.make()
                let pipe = try Kernel.Pipe.pipe()
                let registration = try await actor.register(try Kernel.Descriptor.Duplicate.duplicate(pipe.read), for: .read)

                registration.cancel()
                registration.cancel()

                #expect(await Self.failure { () async throws(Kernel.Event.Failure) in try await registration.perform(for: .read) { _ in () } } == .left(.cancelled))
                await Kernel.Event.Registration.close(registration)
                await actor.shutdown()
            }

            @Test
            func `a shutdown ends each of two waits on one registration`() async throws {
                let (actor, _) = Self.make()
                let pipe = try Kernel.Pipe.pipe()
                let registration = try await actor.register(try Kernel.Descriptor.Duplicate.duplicate(pipe.read), for: .read)
                let waits = (0..<2).map { _ in
                    Task.immediate { await Self.failure { () async throws(Kernel.Event.Failure) in try await registration.wait(for: .read) } }
                }
                _ = await actor.phase

                await actor.shutdown()

                for wait in waits { #expect(await wait.value == .left(.shutdown)) }
            }

            @Test(arguments: [Kernel.Event.Driver.Error.platform(.EINTR), .platform(.ENOMEM)])
            func `a poll error that passes keeps the actor running`(_ error: Kernel.Event.Driver.Error) {
                let state = Kernel.Event.Actor.State()
                let outcome = Thread.Executor.Polling.Outcome(
                    state: state,
                    poll: { (_: (Span<Kernel.Event>) -> Void) throws(Kernel.Event.Driver.Error) in throw error }
                )
                guard case .continue = outcome else {
                    Issue.record("a passing error stopped the actor")
                    return
                }
                #expect(state.phase == .running)
            }

            @Test
            func `each driver error and each failed read or write keeps its meaning`() {
                #expect(Kernel.Event.Error(Kernel.Event.Driver.Error.platform(.EIO)) == .platform(.EIO))
                #expect(Kernel.Event.Error(Kernel.Event.Driver.Error.invalidDescriptor) == .invalidDescriptor)
                #expect(Kernel.Event.Error(Kernel.Event.Driver.Error.notRegistered) == .notRegistered)
                #expect(Kernel.Event.Error(Kernel.Event.Driver.Error.unsupportedPlatform) == .platform(.ENOTSUP))
                #expect(Kernel.Event.Error(Kernel.IO.Read.Error.platform(.init(code: .EIO))) == .platform(.EIO))
                #expect(Kernel.Event.Error(Kernel.IO.Write.Error.platform(.init(code: .EIO))) == .platform(.EIO))
                #expect(Kernel.Event.Error(Kernel.IO.Write.Error.platform(.init(code: .EPIPE))) == .writeClosed)
                #expect(Kernel.Event.Error(Kernel.File.Control.Error.platform(.init(code: .EPERM))) == .platform(.EPERM))
                #expect(Kernel.Event.Error(Kernel.Descriptor.Duplicate.Error.handle(.invalid)) == .invalidDescriptor)
                #expect(Kernel.Event.Error(Kernel.Descriptor.Duplicate.Error.platform(.init(code: .EIO))) == .platform(.EIO))
                #if os(macOS) || os(Linux)
                    #expect(Kernel.Event.Failure(Kernel.Process.Descriptor.Error.create(.ESRCH)) == .right(.platform(.ESRCH)))
                    #expect(Kernel.Event.Failure(Kernel.Process.Descriptor.Error.interrupted) == .left(.cancelled))
                #endif
            }

            @Test
            func `each error describes itself`() {
                let texts: [(Kernel.Event.Error, String)] = [
                    (.invalidDescriptor, "Invalid descriptor"),
                    (.alreadyRegistered, "Already registered"),
                    (.notRegistered, "Not registered"),
                    (.deregistered, "Deregistered while operation pending"),
                    (.readClosed, "Read side closed"),
                    (.writeClosed, "Write side closed"),
                    (.notConnected, "Socket not connected"),
                ]
                for (error, text) in texts { #expect(error.description == text) }
                #expect(Kernel.Event.Error.platform(.EIO).description == "Platform error (\(Error::Error.Code.EIO))")
            }

            final class Held: Sendable {
                let ends: Kernel.Pipe.Descriptors
                init(_ ends: consuming Kernel.Pipe.Descriptors) { self.ends = ends }
            }
        }

        extension Kernel.Event.Actor {

            fileprivate func push(_ event: Kernel.Event) {
                state.dispatch([event].span)
            }
        }
    #endif
#endif
