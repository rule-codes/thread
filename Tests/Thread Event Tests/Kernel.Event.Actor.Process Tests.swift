#if Event && Completion
    #if os(Linux) || os(macOS)
        @_spi(Syscall) import Kernel
        import Kernel_Event
        import Testing
        import Thread

        @testable import Thread_Completion
        @testable import Thread_Event

        @Suite
        struct `Kernel.Event.Actor.Process Tests` {

            @Test
            func `an actor that gets no descriptor says so, and the shared one keeps its answer`() async {
                await #expect(processExitsWith: .success) {
                    let refused = try Self.withoutDescriptors { () -> (own: Bool, shared: Bool) in
                        (
                            Self.failure { () throws(Kernel.Event.Failure) in _ = try Kernel.Event.Actor() } == .right(.platform(.EMFILE)),
                            Self.failure { () throws(Kernel.Event.Failure) in _ = try Kernel.Event.Actor.shared() } == .right(.platform(.EMFILE))
                        )
                    }
                    precondition(refused == (true, true))
                    precondition(Self.failure { () throws(Kernel.Event.Failure) in _ = try Kernel.Event.Actor.shared() } == .right(.platform(.EMFILE)))
                }
            }

            @Test
            func `a shared completion actor that gets no descriptor keeps its answer`() async {
                await #expect(processExitsWith: .success) {
                    func isRefused() -> Bool {
                        do throws(Kernel.Completion.Error) {
                            _ = try Kernel.Completion.Actor.shared()
                            return false
                        } catch { return true }
                    }
                    let refused = try Self.withoutDescriptors { isRefused() }
                    precondition(refused)
                    precondition(isRefused())
                }
            }

            @Test
            func `a registration that writes leaves a handler of SIGPIPE that the program set`() async {
                await #expect(processExitsWith: .success) {
                    unsafe try Kernel.Signal.Action.set(signal: .pipe, Kernel.Signal.Action.Configuration(handler: .ignore))
                    let actor = try Kernel.Event.Actor()
                    let pipe = try Kernel.Pipe.pipe()
                    let registration = try await actor.register(try Kernel.Descriptor.Duplicate.duplicate(pipe.write), for: .write)
                    guard case .ignore = unsafe try Kernel.Signal.Action.get(signal: .pipe).handler else {
                        preconditionFailure("the program's handler is gone")
                    }
                    await Kernel.Event.Registration.close(registration)
                    await actor.shutdown()
                }
            }

            @Test
            func `only a registration that writes changes what SIGPIPE does`() async {
                await #expect(processExitsWith: .success) {
                    func isDefault() throws -> Bool {
                        guard case .default = unsafe try Kernel.Signal.Action.get(signal: .pipe).handler else { return false }
                        return true
                    }
                    let actor = try Kernel.Event.Actor()
                    let pipe = try Kernel.Pipe.pipe()
                    unsafe try Kernel.Signal.Action.set(signal: .pipe, Kernel.Signal.Action.Configuration(handler: .default))

                    let reading = try await actor.register(try Kernel.Descriptor.Duplicate.duplicate(pipe.read), for: .read)
                    let before = try isDefault()
                    precondition(before)
                    let writing = try await actor.register(try Kernel.Descriptor.Duplicate.duplicate(pipe.write), for: .write)
                    let after = try isDefault()
                    precondition(!after)

                    await Kernel.Event.Registration.close(reading)
                    await Kernel.Event.Registration.close(writing)
                    await actor.shutdown()
                }
            }

            #if os(Linux)
                @Test
                func `a second wait on one process that finds no free descriptor says so`() async {
                    await #expect(processExitsWith: .success) {
                        let actor = try Kernel.Event.Actor()
                        let pipe = try Kernel.Pipe.pipe()
                        let registration = try await actor.register(lent: pipe.read)
                        let limit = try Kernel.Resource.Limit.get(.descriptors)
                        try Kernel.Resource.Limit.set(.init(current: 0, maximum: limit.maximum), for: .descriptors)

                        var failure: Kernel.Event.Failure?
                        do throws(Kernel.Event.Failure) { try await actor.wait(exit: pipe.read) } catch { failure = error }

                        try Kernel.Resource.Limit.set(limit, for: .descriptors)
                        precondition(failure == .right(.platform(.EMFILE)))
                        await actor.deregister(registration, lent: pipe.read)
                        await actor.shutdown()
                    }
                }
            #endif

            static func failure(
                _ body: () throws(Kernel.Event.Failure) -> Void
            ) -> Kernel.Event.Failure? {
                do throws(Kernel.Event.Failure) {
                    try body()
                    return nil
                } catch { return error }
            }

            static func withoutDescriptors<R>(_ body: () -> R) throws -> R {
                let limit = try Kernel.Resource.Limit.get(.descriptors)
                try Kernel.Resource.Limit.set(.init(current: 0, maximum: limit.maximum), for: .descriptors)
                let result = body()
                try Kernel.Resource.Limit.set(limit, for: .descriptors)
                return result
            }
        }
    #endif
#endif
