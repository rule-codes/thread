#if Event
    import Kernel_Event

    #if !os(Windows)
        import Kernel
        import Synchronization

        extension Kernel.Event.Registration {

            final class Entry: Sendable {
                let id: Kernel.Event.ID
                let descriptor: Kernel.Descriptor
                let count = Atomic<UInt64>(0)
                let cancelled = Atomic<Bool>(false)

                init(id: Kernel.Event.ID, descriptor: consuming Kernel.Descriptor) {
                    self.id = id
                    self.descriptor = descriptor
                }
            }
        }
    #endif
#endif
