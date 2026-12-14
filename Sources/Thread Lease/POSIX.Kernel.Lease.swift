#if Lease
    #if !os(Windows)
        package import Kernel_Completion
        import Memory
        import Pool_Bounded

        extension POSIX.Kernel {

            @safe
            public struct Lease: ~Copyable {

                var origin: Origin

                package let base: UnsafeMutableRawPointer

                public let capacity: Int

                public private(set) var count: Int

                package init(origin: consuming Origin, base: UnsafeMutableRawPointer, capacity: Int, count: Int) {
                    self.origin = origin
                    unsafe self.base = base
                    self.capacity = capacity
                    self.count = count
                }

                deinit {
                    switch consume origin {
                    case .pool(let loan):
                        loan.release()

                    case .provided(let buffer, let home):
                        home.recycle(buffer)

                    case .registered(let slot, let home):
                        home.free(slot)
                    }
                }
            }
        }

        // swift-linter:disable:next unchecked sendable without reason
        // REASON: a lease is the one owner of its bytes, and it gives them back under the lock of its home, so it can go to another task.
        extension POSIX.Kernel.Lease: @unchecked Sendable {}

        extension POSIX.Kernel.Lease {

            public consuming func release() {}

            public var span: Swift.Span<Byte> {
                @_lifetime(borrow self)
                borrowing get {
                    // SAFETY: the lease owns `capacity` bytes at `base` until it is given back, and `count` never passes `capacity`.
                    let span = unsafe Swift.Span<Byte>(
                        _unsafeStart: base.assumingMemoryBound(to: Byte.self),
                        count: count
                    )
                    return unsafe _overrideLifetime(span, borrowing: self)
                }
            }

            public mutating func fill<E: Swift.Error>(
                _ body: (inout Swift.OutputSpan<Byte>) throws(E) -> Void
            ) throws(E) {
                // SAFETY: the lease owns `capacity` bytes at `base`; the output span says how many of them the body wrote.
                let buffer = unsafe UnsafeMutableBufferPointer<Byte>(
                    start: base.assumingMemoryBound(to: Byte.self),
                    count: capacity
                )
                var output = unsafe Swift.OutputSpan<Byte>(buffer: buffer, initializedCount: 0)
                do throws(E) {
                    try body(&output)
                } catch {
                    count = unsafe output.finalize(for: buffer)
                    throw error
                }
                count = unsafe output.finalize(for: buffer)
            }

            package mutating func filled(_ count: Int) {
                precondition(count >= 0 && count <= capacity, "a lease holds no more bytes than its capacity")
                self.count = count
            }

            package var slot: POSIX.Kernel.Completion.Buffer.Registered.Slot? {
                switch origin {
                case .registered(let slot, _): slot
                case .pool: nil
                case .provided: nil
                }
            }
        }
    #endif
#endif
