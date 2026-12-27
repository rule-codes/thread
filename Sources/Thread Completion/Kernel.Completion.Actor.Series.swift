#if Completion
    #if os(Linux)
        public import Kernel_Completion
        import Synchronization

        extension Kernel.Completion.Actor {

            public final class Series: Sendable {

                public let token: Kernel.Completion.Token

                public let opcode: Kernel.Completion.Submission.Opcode

                // SAFETY: a lock, not an actor: the loop's tick delivers without awaiting, and `isFinished` answers on any thread.
                let state = Mutex<State>(State())

                init(token: Kernel.Completion.Token, opcode: Kernel.Completion.Submission.Opcode) {
                    self.token = token
                    self.opcode = opcode
                }
            }
        }

        extension Kernel.Completion.Actor.Series {

            public var isFinished: Bool { state.withLock { $0.isFinished } }
        }
    #endif
#endif
