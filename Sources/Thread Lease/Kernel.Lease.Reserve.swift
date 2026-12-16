#if Lease
    #if !os(Windows)
        import Kernel
        package import Memory
        import Pool
        import Pool_Bounded

        extension Kernel.Lease {

            package struct Reserve: Sendable {

                let pool: Pool.Bounded<Memory.Heap>

                let size: Memory.Address.Count

                package init?(count: Memory.Pool.Count, size: Memory.Address.Count) {
                    let capacity: Pool.Capacity
                    do throws(Pool.Error) {
                        capacity = try Pool.Capacity(count.underlying)
                    } catch {
                        return nil
                    }
                    self.size = size
                    self.pool = Pool.Bounded<Memory.Heap>(
                        capacity: capacity,
                        create: { () async throws(Pool.Lifecycle.Error) -> sending Memory.Heap in
                            Memory.Heap(byteCount: size, alignment: Memory.Page.size.alignment)
                        },
                        destroy: { _ in }
                    )
                }
            }
        }

        extension Kernel.Lease.Reserve {

            package func lease(
                minimum: Memory.Address.Count
            ) async throws(Kernel.Lease.Error) -> Kernel.Lease {
                guard minimum <= size else { throw .size }
                let loan: Pool.Bounded<Memory.Heap>.Loan
                do throws(Pool.Lifecycle.Error) {
                    loan = try await pool.acquire()
                } catch {
                    switch error {
                    case .cancelled: throw .cancelled
                    case .shutdown, .creationFailed: throw .shutdown
                    }
                }
                let address = Self.address(of: loan.resource)
                // SAFETY: the heap of the loan stays where it is until the loan goes back, and the lease owns the loan.
                return unsafe Kernel.Lease(
                    origin: .pool(loan),
                    base: UnsafeMutableRawPointer(mutating: address.pointer),
                    capacity: Int(bitPattern: size),
                    count: 0
                )
            }

            private static func address(of heap: borrowing Memory.Heap) -> Memory.Address {
                heap.bytes.withUnsafeBytes { bytes in
                    guard let start = bytes.baseAddress else {
                        preconditionFailure("a heap of a pool has bytes")
                    }
                    return unsafe Memory.Address(start)
                }
            }

            package func close() {
                let pool = pool
                Task { await pool.shutdown() }
            }
        }
    #endif
#endif
