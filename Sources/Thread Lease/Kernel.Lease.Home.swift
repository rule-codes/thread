#if Lease
    #if !os(Windows)
        package import Kernel_Completion
        package import Memory
        import Synchronization

        extension Kernel.Lease {

            package final class Home: Sendable {

                // SAFETY: a lease is given back from any task, in a deinit that cannot await, so an actor cannot guard the ring and the slots.
                private let state = Mutex<State>(State())

                package init() {}
            }
        }

        extension Kernel.Lease.Home {

            package func hold(_ supply: consuming Kernel.Completion.Buffer.Supply) {
                let size = Int(bitPattern: supply.size)
                var incoming: Kernel.Completion.Buffer.Supply? = consume supply
                state.withLock { state in
                    unsafe state.supply = incoming.take()
                    state.ring = size
                }
            }

            package func hold(_ slots: consuming Kernel.Completion.Buffer.Registered) {
                let size = slots.size
                var incoming: Kernel.Completion.Buffer.Registered? = consume slots
                state.withLock { state in
                    unsafe state.slots = incoming.take()
                    state.size = size
                }
            }
        }

        extension Kernel.Lease.Home {

            package func slot(
                minimum: Memory.Address.Count
            ) throws(Kernel.Lease.Error) -> (Kernel.Completion.Buffer.Registered.Slot, Memory.Address, Int) {
                try state.withLock { state throws(Kernel.Lease.Error) in
                    guard state.size > .zero else { throw .absent }
                    guard minimum <= state.size else { throw .size }
                    let slot: Kernel.Completion.Buffer.Registered.Slot?
                    do throws(Memory.Pool.Error) {
                        slot = try unsafe state.slots?.allocate()
                    } catch {
                        throw .exhausted
                    }
                    guard let slot, let pointer = unsafe state.slots?.pointer(at: slot) else { throw .absent }
                    return unsafe (slot, Memory.Address(pointer), Int(bitPattern: state.size))
                }
            }

            package func free(_ slot: Kernel.Completion.Buffer.Registered.Slot) {
                state.withLock { state in
                    do throws(Memory.Pool.Error) {
                        try unsafe state.slots?.deallocate(at: slot)
                    } catch {
                        preconditionFailure("a lease holds a slot that its home allocated")
                    }
                }
            }
        }

        extension Kernel.Lease.Home {

            package func lease(
                _ event: Kernel.Completion.Event
            ) throws(Kernel.Lease.Error) -> Kernel.Lease? {
                var lease: Kernel.Lease? = nil
                try state.withLock { state throws(Kernel.Lease.Error) in
                    guard state.ring > 0 else { throw .absent }
                    var buffer: Kernel.Completion.Buffer.Provided?
                    do throws(Kernel.Completion.Error) {
                        buffer = try unsafe state.supply?.take(event)
                    } catch {
                        throw error == .exhausted ? .exhausted : .kernel(error)
                    }
                    guard let buffer = buffer.take() else { return }
                    let count = buffer.count
                    let address = buffer.address
                    // SAFETY: the buffer lies in the ring's memory, which the ring keeps while the lease holds the buffer.
                    lease = unsafe Kernel.Lease(
                        origin: .provided(buffer, self),
                        base: UnsafeMutableRawPointer(mutating: address.pointer),
                        capacity: state.ring,
                        count: count
                    )
                }
                return lease
            }

            package func recycle(_ buffer: consuming Kernel.Completion.Buffer.Provided) {
                var buffer: Kernel.Completion.Buffer.Provided? = consume buffer
                state.withLock { _ in
                    _ = buffer.take()
                }
            }
        }

        extension Kernel.Completion.Buffer.Provided {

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
