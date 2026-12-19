#if Event && Completion
    #if os(Linux) && !DEBUG
        @_spi(Syscall) import Kernel
        import Linux_Kernel_Memory_Standard
        import Testing

        @testable import Thread_Event
        @testable import Thread_Completion

        extension Kernel.Event.Actor {

            func allocations(
                waits rounds: Int,
                on registration: borrowing Registration
            ) async throws(Kernel.Event.Failure) -> Cardinal {
                let edges = [Kernel.Event(id: registration.id, interest: .read)]
                var calls: Cardinal = .zero
                for _ in 0..<rounds {
                    let before = Linux.Memory.Allocation.Count.capture()
                    state.dispatch(edges.span)
                    try await wait(registration, for: .read)
                    let after = Linux.Memory.Allocation.Count.capture()
                    calls += after.calls.subtract.saturating(before.calls)
                }
                return calls
            }
        }

        @Suite(.serialized)
        struct `Kernel.Event.Actor.Edge Allocation Tests` {}

        extension `Kernel.Event.Actor.Edge Allocation Tests` {

            @Test(.timeLimit(.minutes(1)))
            func `an edge and the wait it ends allocate nothing`() async throws {
                let actor = try Kernel.Event.Actor()
                let pipe = try Kernel.Pipe.pipe()
                let registration = try await actor.register(lent: pipe.read)

                _ = try await actor.allocations(waits: 10, on: registration)
                let count = try await actor.allocations(waits: 1_000, on: registration)

                #expect(count == 0)
                await actor.deregister(registration, lent: pipe.read)
                await actor.shutdown()
            }
        }

    #endif
#endif
