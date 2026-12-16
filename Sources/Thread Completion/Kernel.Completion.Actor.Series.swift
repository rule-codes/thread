#if Completion
    #if os(Linux)
        public import Kernel_Completion

        extension Kernel.Completion.Actor {

            // SAFETY: each continuation it holds is resumed once: it leaves `waiters` when it is resumed.
            @safe
            // swift-linter:disable:next unchecked sendable without reason
            // REASON: only the completion thread touches its state: the loop's tick delivers to it there, and every method of the actor that reads it runs on that loop.
            public final class Series: @unchecked Sendable {

                public let token: Kernel.Completion.Token

                public let opcode: Kernel.Completion.Submission.Opcode

                var events: [Kernel.Completion.Event] = []

                var head = 0

                var waiters: [UnsafeContinuation<Void, Never>] = unsafe []

                var delivered = false

                var cancelled = false

                var abandoned = false

                init(token: Kernel.Completion.Token, opcode: Kernel.Completion.Submission.Opcode) {
                    self.token = token
                    self.opcode = opcode
                    events.reserveCapacity(16)
                    unsafe waiters.reserveCapacity(4)
                }
            }
        }

        extension Kernel.Completion.Actor.Series {

            public var isFinished: Bool { delivered && head == events.count }

            func deliver(_ event: Kernel.Completion.Event) {
                events.append(event)
                if !event.flags.contains(.more) {
                    finish()
                } else if unsafe !waiters.isEmpty {
                    unsafe waiters.removeFirst().resume()
                }
            }

            func finish() {
                delivered = true
                wake()
            }

            func wake() {
                while let waiter = unsafe waiters.popLast() {
                    unsafe waiter.resume()
                }
            }

            func take() -> Kernel.Completion.Event? {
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
