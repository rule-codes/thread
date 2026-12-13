#if Event
    #if !os(Windows)
        import Synchronization

        extension POSIX.Kernel.Event.Actor {

            internal final class Handle: Sendable {
                let binding = Mutex<Binding?>(nil)

                init() {}
            }
        }

        extension POSIX.Kernel.Event.Actor.Handle {

            var actor: POSIX.Kernel.Event.Actor?? {
                binding.withLock { bound in bound.map { $0.actor } }
            }

            func bind(_ actor: POSIX.Kernel.Event.Actor) {
                binding.withLock { $0 = Binding(actor: actor) }
            }
        }

    #endif
#endif
