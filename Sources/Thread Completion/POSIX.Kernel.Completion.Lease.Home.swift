#if Completion
    #if !os(Windows)
        import Kernel_Completion
        import Memory
        import Synchronization

        extension POSIX.Kernel.Completion.Lease {

            // swift-linter:disable:next unchecked sendable without reason
            // REASON: a lease is given back from any task, and the ring and the slots are not safe to share; every take and every give-back runs under `lock`.
            final class Home: @unchecked Sendable {

                // swift-linter:disable:next lock without reason
                // REASON: a lease is given back from any task, in a deinit that cannot await, so an actor cannot guard the ring and the slots; they are ~Copyable and not Sendable, so they stay beside the lock.
                private let lock = Mutex<Void>(())

                private var supply: POSIX.Kernel.Completion.Buffer.Supply?

                private var slots: POSIX.Kernel.Completion.Buffer.Registered?

                private var ring = 0

                private var size: Memory.Address.Count = .zero

                init() {}
            }
        }

        extension POSIX.Kernel.Completion.Lease.Home {

            func hold(_ supply: consuming POSIX.Kernel.Completion.Buffer.Supply) {
                let size = Int(bitPattern: supply.size)
                var incoming: POSIX.Kernel.Completion.Buffer.Supply? = consume supply
                lock.withLock { _ in
                    self.supply = incoming.take()
                    self.ring = size
                }
            }

            func hold(_ slots: consuming POSIX.Kernel.Completion.Buffer.Registered) {
                let size = slots.size
                var incoming: POSIX.Kernel.Completion.Buffer.Registered? = consume slots
                lock.withLock { _ in
                    self.slots = incoming.take()
                    self.size = size
                }
            }
        }

        extension POSIX.Kernel.Completion.Lease.Home {

            func slot(
                minimum: Memory.Address.Count
            ) throws(POSIX.Kernel.Completion.Lease.Error) -> (POSIX.Kernel.Completion.Buffer.Registered.Slot, Memory.Address, Int) {
                try lock.withLock { _ throws(POSIX.Kernel.Completion.Lease.Error) in
                    guard size > .zero else { throw .absent }
                    guard minimum <= size else { throw .size }
                    let slot: POSIX.Kernel.Completion.Buffer.Registered.Slot?
                    do throws(Memory.Pool.Error) {
                        slot = try slots?.allocate()
                    } catch {
                        throw .exhausted
                    }
                    guard let slot, let pointer = unsafe slots?.pointer(at: slot) else { throw .absent }
                    return unsafe (slot, Memory.Address(pointer), Int(bitPattern: size))
                }
            }

            func free(_ slot: POSIX.Kernel.Completion.Buffer.Registered.Slot) {
                lock.withLock { _ in
                    do throws(Memory.Pool.Error) {
                        try slots?.deallocate(at: slot)
                    } catch {
                        preconditionFailure("a lease holds a slot that its home allocated")
                    }
                }
            }
        }

        extension POSIX.Kernel.Completion.Lease.Home {

            func lease(
                _ event: POSIX.Kernel.Completion.Event
            ) throws(POSIX.Kernel.Completion.Lease.Error) -> POSIX.Kernel.Completion.Lease? {
                var lease: POSIX.Kernel.Completion.Lease? = nil
                try lock.withLock { _ throws(POSIX.Kernel.Completion.Lease.Error) in
                    guard ring > 0 else { throw .absent }
                    var buffer: POSIX.Kernel.Completion.Buffer.Provided?
                    do throws(POSIX.Kernel.Completion.Error) {
                        buffer = try supply?.take(event)
                    } catch {
                        throw error == .exhausted ? .exhausted : .kernel(error)
                    }
                    guard let buffer = buffer.take() else { return }
                    let count = buffer.count
                    let address = buffer.address
                    // SAFETY: the buffer lies in the ring's memory, which the ring keeps while the lease holds the buffer.
                    lease = unsafe POSIX.Kernel.Completion.Lease(
                        origin: .provided(buffer, self),
                        base: UnsafeMutableRawPointer(mutating: address.pointer),
                        capacity: ring,
                        count: count
                    )
                }
                return lease
            }

            func recycle(_ buffer: consuming POSIX.Kernel.Completion.Buffer.Provided) {
                var buffer: POSIX.Kernel.Completion.Buffer.Provided? = consume buffer
                lock.withLock { _ in
                    _ = buffer.take()
                }
            }
        }

        extension POSIX.Kernel.Completion.Buffer.Provided {

            fileprivate var address: Memory.Address {
                span.withUnsafeBufferPointer { bytes in
                    guard let start = bytes.baseAddress else {
                        preconditionFailure("a buffer of a ring has an address")
                    }
                    return unsafe Memory.Address(start)
                }
            }
        }
    #endif
#endif
