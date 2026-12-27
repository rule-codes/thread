#if Completion
    #if os(Windows)
        import Kernel
        import Thread_Completion

        extension Kernel.Descriptor {

            struct Block: ~Copyable, Sendable {
                private let heap = Memory.Heap(byteCount: 65_536, alignment: .`16`)

                init() {}
            }
        }

        extension Kernel.Descriptor.Block {

            static var capacity: Int { 65_536 }

            static var brokenPipe: UInt32 { 109 }

            var base: UnsafeMutableRawPointer { unsafe UnsafeMutableRawPointer(unchecked: heap.base) }
        }
    #endif
#endif
