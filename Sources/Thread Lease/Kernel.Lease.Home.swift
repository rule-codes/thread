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
                var incoming: Kernel.Completion.Buffer.Supply? = consume supply
                state.withLock { $0.supply = incoming.take() }
            }

            package var isRegistered: Bool {
                state.withLock { $0.slots != nil }
            }

            package func hold(_ slots: consuming Kernel.Completion.Buffer.Registered) {
                var incoming: Kernel.Completion.Buffer.Registered? = consume slots
                state.withLock { $0.slots = incoming.take() }
            }
        }

        extension Kernel.Lease.Home {

            package func slot(
                minimum: Memory.Address.Count
            ) throws(Kernel.Lease.Error) -> (Kernel.Completion.Buffer.Registered.Slot, Memory.Address, Int) {
                try state.withLock { state throws(Kernel.Lease.Error) in
                    guard let lent = try state.slots?.lend(minimum: minimum) else { throw .absent }
                    return lent
                }
            }

            package func free(_ slot: Kernel.Completion.Buffer.Registered.Slot) {
                state.withLock { state in
                    do throws(Memory.Pool.Error) {
                        try state.slots?.deallocate(at: slot)
                    } catch {
                    }
                }
            }
        }

        extension Kernel.Lease.Home {

            package func lease(
                _ event: Kernel.Completion.Event
            ) throws(Kernel.Lease.Error) -> Kernel.Lease? {
                var buffer: Kernel.Completion.Buffer.Provided? = nil
                let size = try state.withLock { state throws(Kernel.Lease.Error) in
                    guard let size = state.supply?.size else { throw .absent }
                    do throws(Kernel.Completion.Error) {
                        buffer = try state.supply?.take(event)
                    } catch {
                        throw error == .exhausted ? .exhausted : .kernel(error)
                    }
                    return Int(bitPattern: size)
                }
                guard let buffer = buffer.take() else { return nil }
                let count = buffer.count
                let address = buffer.address
                // SAFETY: the buffer lies in the ring's memory, which the ring keeps while the lease holds the buffer.
                var lease = unsafe Kernel.Lease(origin: .provided(buffer, self), address: address, capacity: size)
                try lease.filled(count)
                return lease
            }

            package func recycle(_ buffer: consuming Kernel.Completion.Buffer.Provided) {
                var buffer: Kernel.Completion.Buffer.Provided? = consume buffer
                state.withLock { _ in
                    _ = buffer.take()
                }
            }
        }

        extension Kernel.Completion.Buffer.Registered {

            fileprivate mutating func lend(
                minimum: Memory.Address.Count
            ) throws(Kernel.Lease.Error) -> (Slot, Memory.Address, Int) {
                guard minimum <= size else { throw .size }
                let slot: Slot
                do throws(Memory.Pool.Error) {
                    slot = try allocate()
                } catch {
                    throw .exhausted
                }
                return unsafe (slot, Memory.Address(pointer(at: slot)), Int(bitPattern: size))
            }
        }

        extension Kernel.Completion.Buffer.Provided {

            fileprivate var address: Memory.Address {
                span.withUnsafeBufferPointer { bytes in
                    Memory.Address(Ordinal(UInt(bitPattern: bytes.baseAddress)))
                }
            }
        }
    #endif
#endif
