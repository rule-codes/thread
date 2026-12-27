#if Completion
    #if os(Linux)
        import Kernel_Completion

        extension Kernel.Completion.Actor.Series {

            // SAFETY: each continuation it holds is resumed once: it leaves `waiters` when it is resumed.
            @safe
            struct State {

                private(set) var events: [Kernel.Completion.Event] = []

                private var head = 0

                private(set) var waiters: [UnsafeContinuation<Void, Never>] = unsafe []

                private(set) var delivered = false

                private(set) var cancelled = false

                var abandoned = false

                init() {
                    events.reserveCapacity(16)
                    unsafe waiters.reserveCapacity(4)
                }
            }
        }

        extension Kernel.Completion.Actor.Series.State {

            var isFinished: Bool { delivered && head == events.count }

            mutating func deliver(_ event: Kernel.Completion.Event) {
                events.append(event)
                if !event.flags.contains(.more) {
                    finish()
                } else if unsafe !waiters.isEmpty {
                    unsafe waiters.removeFirst().resume()
                }
            }

            mutating func finish() {
                delivered = true
                wake()
            }

            mutating func add(_ waiter: UnsafeContinuation<Void, Never>) {
                unsafe waiters.append(waiter)
            }

            mutating func wake() {
                while let waiter = unsafe waiters.popLast() {
                    unsafe waiter.resume()
                }
            }

            mutating func take() -> Kernel.Completion.Event? {
                guard head < events.count else { return nil }
                let event = events[head]
                head += 1
                if head == events.count {
                    events.removeAll(keepingCapacity: true)
                    head = 0
                }
                return event
            }

            mutating func cancel() -> Bool {
                guard !delivered, !cancelled else { return false }
                cancelled = true
                return true
            }
        }
    #endif
#endif
