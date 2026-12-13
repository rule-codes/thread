#if Completion
    #if !os(Windows)
        import Synchronization

        extension POSIX.Kernel.Completion.Actor {

            internal final class Handle: Sendable {
                let binding = Mutex<Binding?>(nil)

                init() {}
            }
        }

        extension POSIX.Kernel.Completion.Actor.Handle {

            var actor: POSIX.Kernel.Completion.Actor?? {
                binding.withLock { bound in bound.map { $0.actor } }
            }

            func bind(_ actor: POSIX.Kernel.Completion.Actor) {
                binding.withLock { $0 = Binding(actor: actor) }
            }
        }

    #endif
#endif
