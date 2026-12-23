#if Lease
    #if !os(Windows)
        package import Kernel_Completion
        import Memory
        import Pool_Bounded

        extension Kernel {

            @safe
            public struct Lease: ~Copyable {

                var origin: Origin

                package let base: UnsafeMutableRawPointer

                public let capacity: Int

                public private(set) var count: Int

                package private(set) var start = 0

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

        // SAFETY: a lease is the one owner of its bytes, and it gives them back under the lock of its home, so it can go to another task.
        extension Kernel.Lease: @unchecked Sendable {}

        extension Kernel.Lease {

            public consuming func release() {}

            public var span: Swift.Span<Byte> {
                @_lifetime(borrow self)
                borrowing get {
                    // SAFETY: the lease owns `capacity` bytes at `base` until it is given back, and `start + count` never passes `capacity`.
                    let span = unsafe Swift.Span<Byte>(
                        _unsafeStart: first.assumingMemoryBound(to: Byte.self),
                        count: count
                    )
                    return unsafe _overrideLifetime(span, borrowing: self)
                }
            }

            public var mutableSpan: Swift.MutableSpan<Byte> {
                @_lifetime(&self)
                mutating get {
                    // SAFETY: the lease is the one owner of `capacity` bytes at `base`, and the span holds it exclusively; `start + count` never passes `capacity`.
                    let span = unsafe Swift.MutableSpan<Byte>(
                        _unsafeStart: first.assumingMemoryBound(to: Byte.self),
                        count: count
                    )
                    return unsafe _overrideLifetime(span, mutating: &self)
                }
            }

            public var freeCapacity: Int { capacity - count }

            public mutating func fill<E: Swift.Error>(
                _ body: (inout Swift.OutputSpan<Byte>) throws(E) -> Void
            ) throws(E) {
                filled(0)
                try append(body)
            }

            public mutating func append<E: Swift.Error>(
                _ body: (inout Swift.OutputSpan<Byte>) throws(E) -> Void
            ) throws(E) {
                if start > 0 {
                    // SAFETY: the filled bytes and the place they move to both lie in the lease's own bytes, and the copy allows them to overlap.
                    unsafe base.copyMemory(from: first, byteCount: count)
                    start = 0
                }
                // SAFETY: the lease owns `capacity` bytes at `base`, of which the first `count` are filled; the output span covers the rest and says how many of them the body wrote.
                let buffer = unsafe UnsafeMutableBufferPointer<Byte>(
                    start: base.advanced(by: count).assumingMemoryBound(to: Byte.self),
                    count: freeCapacity
                )
                var output = unsafe Swift.OutputSpan<Byte>(buffer: buffer, initializedCount: 0)
                do throws(E) {
                    try body(&output)
                } catch {
                    count += unsafe output.finalize(for: buffer)
                    throw error
                }
                count += unsafe output.finalize(for: buffer)
            }

            public mutating func truncate(to count: Cardinal) {
                precondition(count <= Cardinal(UInt(self.count)), "a lease is shortened to at most the bytes it holds")
                self.count = Int(bitPattern: count)
            }

            public mutating func remove(first count: Cardinal) {
                precondition(count <= Cardinal(UInt(self.count)), "a lease gives up no more bytes than it holds")
                start += Int(bitPattern: count)
                self.count -= Int(bitPattern: count)
            }

            package mutating func filled(_ count: Int) {
                precondition(count >= 0 && count <= capacity, "a lease holds no more bytes than its capacity")
                self.count = count
                start = 0
            }

            package var first: UnsafeMutableRawPointer {
                // SAFETY: `start` never passes `capacity`, so the address lies in the lease's own bytes or at their end.
                unsafe base.advanced(by: start)
            }

            package var slot: Kernel.Completion.Buffer.Registered.Slot? {
                switch origin {
                case .registered(let slot, _): slot
                case .pool: nil
                case .provided: nil
                }
            }
        }
    #endif
#endif
