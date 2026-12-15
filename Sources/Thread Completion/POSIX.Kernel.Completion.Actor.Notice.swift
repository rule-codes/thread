#if Completion
    #if os(Linux)
        import Kernel_Completion

        extension POSIX.Kernel.Completion.Actor {

            // SAFETY: the continuation it holds is resumed once: it leaves `waiter` when it is resumed.
            @safe
            // swift-linter:disable:next unchecked sendable without reason
            // REASON: only the completion thread touches it: the actor's methods and the loop's tick both run there.
            final class Notice: @unchecked Sendable {

                private var arrived = false

                private var waiter: UnsafeContinuation<Void, Never>?

                init() {}
            }
        }

        extension POSIX.Kernel.Completion.Actor.Notice {

            func arrive() {
                arrived = true
                if let waiter = unsafe waiter.take() {
                    unsafe waiter.resume()
                }
            }

            func wait() async {
                guard !arrived else { return }
                await unsafe withUnsafeContinuation { (continuation: UnsafeContinuation<Void, Never>) in
                    unsafe self.waiter = continuation
                }
            }
        }
    #endif
#endif
