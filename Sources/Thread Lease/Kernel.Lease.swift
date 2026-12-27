#if Lease
    #if os(Windows)
        package import Kernel
    #else
        package import Kernel_Completion
    #endif
    import Memory
    import Pool_Bounded

    extension Kernel {

        @safe
        public struct Lease: ~Copyable {

            var origin: Origin

            package let address: Memory.Address

            public let capacity: Int

            public private(set) var count = 0

            package private(set) var start = 0

            @unsafe
            package init(origin: consuming Origin, address: Memory.Address, capacity: Int) {
                self.origin = origin
                self.address = address
                self.capacity = max(capacity, 0)
            }

            deinit {
                switch consume origin {
                case .pool(let loan):
                    loan.release()

                #if !os(Windows)
                    case .provided(let buffer, let home):
                        home.recycle(buffer)

                    case .registered(let slot, let home):
                        home.free(slot)
                #endif
                }
            }
        }
    }

    extension Kernel.Lease: Sendable {}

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
            count = 0
            start = 0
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
                unsafe took(&output, of: buffer)
                throw error
            }
            unsafe took(&output, of: buffer)
        }

        private mutating func took(
            _ output: inout Swift.OutputSpan<Byte>,
            of buffer: UnsafeMutableBufferPointer<Byte>
        ) {
            // SAFETY: the bytes are only counted. A body that put another span in the place of the lease's filled nothing of the lease.
            count += unsafe output.withUnsafeMutableBufferPointer { bytes, filled in
                unsafe bytes.baseAddress == buffer.baseAddress ? filled : 0
            }
        }

        public mutating func truncate(to count: Cardinal) throws(Kernel.Lease.Error) {
            let kept = Int(clamping: count)
            guard kept <= self.count else { throw .size }
            self.count = kept
        }

        public mutating func remove(first count: Cardinal) throws(Kernel.Lease.Error) {
            let removed = Int(clamping: count)
            guard removed <= self.count else { throw .size }
            start += removed
            self.count -= removed
        }

        package mutating func filled(_ count: Int) throws(Kernel.Lease.Error) {
            guard count >= 0, count <= capacity else { throw .size }
            self.count = count
            start = 0
        }

        package var base: UnsafeMutableRawPointer {
            unsafe UnsafeMutableRawPointer(unchecked: address)
        }

        package var first: UnsafeMutableRawPointer {
            // SAFETY: `start` never passes `capacity`, so the address lies in the lease's own bytes or at their end.
            unsafe base.advanced(by: start)
        }

        #if !os(Windows)
            package var slot: Kernel.Completion.Buffer.Registered.Slot? {
                switch origin {
                case .registered(let slot, _): slot
                case .pool: nil
                case .provided: nil
                }
            }
        #endif
    }
#endif
