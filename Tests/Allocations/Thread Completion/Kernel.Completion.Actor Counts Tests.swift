#if (os(macOS) || os(Linux)) && !DEBUG
    #if os(Linux)
        @_spi(Syscall) import Kernel
        import Kernel_Memory_Allocation
        import Linux_Kernel
        import Memory
        import Testing
        import Thread_Completion

        extension Kernel.Completion.Actor {

            static var allocations: Swift.UInt {
                do throws(Memory.Allocation.Count.Error) {
                    return try Memory.Allocation.Count.capture().calls.rawValue
                } catch {
                    preconditionFailure("allocations are not counted: \(error)")
                }
            }

            func allocations(leases rounds: Int) async throws(Kernel.Lease.Error) -> Swift.UInt {
                let before = Self.allocations
                for _ in 0..<rounds {
                    var pooled = try await lease(minimum: 16)
                    pooled.fill { output in output.append(Byte(1)) }
                    pooled.release()
                    var slot = try lease(slot: 16)
                    slot.fill { output in output.append(Byte(1)) }
                    slot.release()
                }
                return Self.allocations - before
            }

            func allocations(reads rounds: Int) async throws -> Swift.UInt {
                let first = try Kernel.Pipe.pipe()
                let second = try Kernel.Pipe.pipe()
                let byte = UnsafeMutableRawBufferPointer.allocate(byteCount: 1, alignment: 1)
                defer { unsafe byte.deallocate() }
                unsafe byte[0] = 0x01
                var calls: Swift.UInt = 0
                for round in 0..<rounds {
                    _ = unsafe try Kernel.IO.Write.write(first.write, from: UnsafeRawBufferPointer(byte))
                    let pooled = try Kernel.Descriptor.Duplicate.duplicate(first.read)
                    _ = unsafe try Kernel.IO.Write.write(second.write, from: UnsafeRawBufferPointer(byte))
                    let registered = try Kernel.Descriptor.Duplicate.duplicate(second.read)
                    let before = Self.allocations
                    var lease = try await lease(minimum: 16)
                    let pooledCount = try await read(into: &lease, from: consume pooled)
                    lease.release()
                    var slot = try self.lease(slot: 16)
                    let slotCount = try await read(into: &slot, from: consume registered)
                    slot.release()
                    let after = Self.allocations
                    precondition(pooledCount == Cardinal.one && slotCount == Cardinal.one, "round \(round) reads one byte twice")
                    calls += after - before
                }
                return calls
            }
        }

        extension Allocations {

            @Test(.enabled(if: Kernel.IO.Uring.isSupported, "the kernel refuses io_uring"))
            func `a lease of the completion loop and its give-back allocate nothing`() async throws {
                let actor = try Kernel.Completion.Actor()
                await actor.pool(count: 2, size: 4096)
                try await actor.register(slots: 2, size: 4096)

                _ = try await actor.allocations(leases: 10)
                let count = try await actor.allocations(leases: 1_000)

                Self.report("Kernel.Completion.Actor.lease(minimum:)", expected: 0, count: count)
                await actor.shutdown()
            }

            @Test(.enabled(if: Kernel.IO.Uring.isSupported, "the kernel refuses io_uring"))
            func `a read into a lease allocates nothing on a task that prefers the loop's executor`() async throws {
                let actor = try Kernel.Completion.Actor()
                await actor.pool(count: 2, size: 4096)
                try await actor.register(slots: 2, size: 4096)

                let count = try await Task(executorPreference: actor.executor) {
                    _ = try await actor.allocations(reads: 10)
                    return try await actor.allocations(reads: 1_000)
                }.value

                Self.report("Kernel.Completion.Actor.read(into:from:offset:)", expected: 0, count: count)
                await actor.shutdown()
            }
        }
    #endif
#endif
