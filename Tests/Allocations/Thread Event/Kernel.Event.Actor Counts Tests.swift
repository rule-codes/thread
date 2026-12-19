#if (os(macOS) || os(Linux)) && !DEBUG
    @_spi(Syscall) import Kernel
    import Memory
    import Testing
    @_spi(Testing) import Thread_Event

    #if os(macOS)
        import Apple_Darwin
        import Apple_Darwin_Memory
    #else
        import Linux_Kernel
        import Linux_Kernel_Memory_Standard
    #endif

    extension Kernel.Event.Actor {

        static var allocations: Swift.UInt {
            #if os(macOS)
                Apple_Darwin::Darwin.Memory.Allocation.Count.capture().calls.rawValue
            #else
                Linux.Memory.Allocation.Count.capture().calls.rawValue
            #endif
        }

        func allocations(
            waits rounds: Int,
            on registration: borrowing Registration
        ) async throws(Kernel.Event.Failure) -> Swift.UInt {
            let edges = [Kernel.Event(id: registration.id, interest: .read)]
            let before = Self.allocations
            for _ in 0..<rounds {
                deliver(edges.span)
                try await wait(registration, for: .read)
            }
            return Self.allocations - before
        }

        func allocations(leases rounds: Int) async throws(Kernel.Lease.Error) -> Swift.UInt {
            let before = Self.allocations
            for _ in 0..<rounds {
                var pooled = try await lease(minimum: 16)
                pooled.fill { output in output.append(Byte(1)) }
                pooled.release()
            }
            return Self.allocations - before
        }
    }

    extension Allocations {

        @Test(.timeLimit(.minutes(1)))
        func `an edge and the wait it ends allocate nothing`() async throws {
            let actor = try Kernel.Event.Actor()
            let pipe = try Kernel.Pipe.pipe()
            let registration = try await actor.register(lent: pipe.read)

            _ = try await actor.allocations(waits: 10, on: registration)
            let count = try await actor.allocations(waits: 1_000, on: registration)

            Self.report("Kernel.Event.Actor.wait(_:for:)", expected: 0, count: count)
            await actor.deregister(registration, lent: pipe.read)
            await actor.shutdown()
        }

        @Test(.timeLimit(.minutes(1)))
        func `a lease of the event loop and its give-back allocate nothing`() async throws {
            let actor = try Kernel.Event.Actor()
            await actor.pool(count: 2, size: 4096)

            _ = try await actor.allocations(leases: 10)
            let count = try await actor.allocations(leases: 1_000)

            Self.report("Kernel.Event.Actor.lease(minimum:)", expected: 0, count: count)
            await actor.shutdown()
        }
    }
#endif
