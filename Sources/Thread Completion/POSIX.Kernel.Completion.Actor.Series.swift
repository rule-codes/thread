#if Completion
    #if os(Linux)
        public import Kernel_Completion

        extension POSIX.Kernel.Completion.Actor {

            // SAFETY: each continuation it holds is resumed once: it leaves `waiters` when it is resumed.
            @safe
            // swift-linter:disable:next unchecked sendable without reason
            // REASON: only the completion thread touches its state: the loop's tick delivers to it there, and every method of the actor that reads it runs on that loop.
            public final class Series: @unchecked Sendable {

                public let token: POSIX.Kernel.Completion.Token

                public let opcode: POSIX.Kernel.Completion.Submission.Opcode

                var events: [POSIX.Kernel.Completion.Event] = []

                var head = 0

                var waiters: [UnsafeContinuation<Void, Never>] = unsafe []

                var delivered = false

                var cancelled = false

                var abandoned = false

                init(token: POSIX.Kernel.Completion.Token, opcode: POSIX.Kernel.Completion.Submission.Opcode) {
                    self.token = token
                    self.opcode = opcode
                    events.reserveCapacity(16)
                    unsafe waiters.reserveCapacity(4)
                }
            }
        }

        extension POSIX.Kernel.Completion.Actor.Series {

            public var isFinished: Bool { delivered && head == events.count }

            func deliver(_ event: POSIX.Kernel.Completion.Event) {
                events.append(event)
                if !event.flags.contains(.more) { delivered = true }
                if delivered {
                    while let waiter = unsafe waiters.popLast() {
                        unsafe waiter.resume()
                    }
                } else if unsafe !waiters.isEmpty {
                    unsafe waiters.removeFirst().resume()
                }
            }

            func take() -> POSIX.Kernel.Completion.Event? {
                guard head < events.count else { return nil }
                let event = events[head]
                head += 1
                if head == events.count {
                    events.removeAll(keepingCapacity: true)
                    head = 0
                }
                return event
            }
        }
    #endif
#endif
