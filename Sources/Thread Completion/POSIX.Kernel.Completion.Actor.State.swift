#if Completion
    #if !os(Windows)
        import Kernel_Completion
        import Dictionary
        import Hash_Table_Indexed
        import Memory
        import Thread_Lease

        extension POSIX.Kernel.Completion.Actor {

            // swift-linter:disable:next unchecked sendable without reason
            // REASON: only the completion thread touches it: the loop's tick runs there, and so does every method of the actor, whose executor is that loop.
            final class State: @unchecked Sendable {
                var entries: Registry = Registry()
                var next: UInt64 = 1
                let home = POSIX.Kernel.Lease.Home()
                var reserve: POSIX.Kernel.Lease.Reserve?
                var group: POSIX.Kernel.Completion.Buffer.Group = .none

                init() {}
            }
        }

        extension POSIX.Kernel.Completion.Actor.State {

            // swift-format-ignore: UseShorthandTypeNames
            typealias Registry = Dictionary::Dictionary<  // swiftlint:disable:this syntactic_sugar
                POSIX.Kernel.Completion.Token, POSIX.Kernel.Completion.Entry
            >
        }

        extension POSIX.Kernel.Completion.Actor.State {

            func token() -> POSIX.Kernel.Completion.Token {
                let raw = next
                next &+= 1
                return POSIX.Kernel.Completion.Token(raw)
            }

            func dispatch(_ events: Span<POSIX.Kernel.Completion.Event>) {
                for index in events.indices {
                    let event = events[index]
                    if let entry = entries.remove(forKey: event.token) {
                        if entry.cancelled && !event.result.isSuccess {
                            entry.cancel()
                        } else {
                            entry.resolve(with: event)
                        }
                    }
                }
            }
        }

    #endif
#endif
