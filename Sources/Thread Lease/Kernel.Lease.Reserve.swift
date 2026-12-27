#if Lease
    import Kernel
    package import Memory
    import Pool
    import Pool_Bounded

    extension Kernel.Lease {

        package struct Reserve: Sendable {

            let pool: Pool.Bounded<Memory.Heap>

            let size: Memory.Address.Count

            let bytes: Int

            package init?(count: Memory.Pool.Count, size: Memory.Address.Count) {
                guard let bytes = Int(exactly: size.underlying.rawValue) else { return nil }
                let capacity: Pool.Capacity
                do throws(Pool.Error) {
                    capacity = try Pool.Capacity(count.underlying)
                } catch {
                    return nil
                }
                let alignment: Memory.Alignment
                do throws(Memory.Alignment.Error) {
                    alignment = try Memory.Page.size.alignment
                } catch {
                    return nil
                }
                self.size = size
                self.bytes = bytes
                self.pool = Pool.Bounded<Memory.Heap>(
                    capacity: capacity,
                    create: { () async throws(Pool.Lifecycle.Error) -> sending Memory.Heap in
                        Memory.Heap(byteCount: size, alignment: alignment)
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
                case .shutdown, .creationFailed, .timeout: throw .shutdown
                }
            }
            let address = loan.resource.base
            // SAFETY: the heap of the loan stays where it is until the loan goes back, and the lease owns the loan.
            return unsafe Kernel.Lease(
                origin: .pool(loan),
                address: address,
                capacity: bytes
            )
        }

        package func close() {
            pool.shutdown.begin()
        }
    }
#endif
