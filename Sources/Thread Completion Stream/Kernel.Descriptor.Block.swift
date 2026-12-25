#if Completion
    #if os(Windows)
        import Kernel

        extension Kernel.Descriptor {

            // SAFETY: one reader or writer owns the block, and it is used only by the one operation in flight, which the caller awaits to its end.
            @safe
            final class Block: @unchecked Sendable {
                static var capacity: Int { 65_536 }

                static var brokenPipe: UInt32 { 109 }

                let base: UnsafeMutableRawPointer

                init() {
                    unsafe base = .allocate(byteCount: Self.capacity, alignment: 16)
                }

                deinit {
                    unsafe base.deallocate()
                }
            }
        }
    #endif
#endif
