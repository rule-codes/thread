#if Completion
    #if !os(Windows)
        @_spi(Syscall) import Kernel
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
                var submitted: UInt = 0
                let home = POSIX.Kernel.Lease.Home()
                var reserve: POSIX.Kernel.Lease.Reserve?
                var group: POSIX.Kernel.Completion.Buffer.Group = .none
                #if os(Linux)
                    var series: Streams = Streams()
                    var notices: Notices = Notices()
                    var noticed: UInt = 0
                #endif

                init() {}
            }
        }

        extension POSIX.Kernel.Completion.Actor.State {

            // swift-format-ignore: UseShorthandTypeNames
            typealias Registry = Dictionary::Dictionary<  // swiftlint:disable:this syntactic_sugar
                POSIX.Kernel.Completion.Token, POSIX.Kernel.Completion.Entry
            >
        }

        #if os(Linux)
            extension POSIX.Kernel.Completion.Actor.State {

                // swift-format-ignore: UseShorthandTypeNames
                typealias Streams = Dictionary::Dictionary<  // swiftlint:disable:this syntactic_sugar
                    POSIX.Kernel.Completion.Token, POSIX.Kernel.Completion.Actor.Series
                >

                // swift-format-ignore: UseShorthandTypeNames
                typealias Notices = Dictionary::Dictionary<  // swiftlint:disable:this syntactic_sugar
                    POSIX.Kernel.Completion.Token, POSIX.Kernel.Completion.Actor.Notice
                >
            }
        #endif

        extension POSIX.Kernel.Completion.Actor.State {

            func token() -> POSIX.Kernel.Completion.Token {
                let raw = next
                next &+= 1
                return POSIX.Kernel.Completion.Token(raw)
            }

            func dispatch(_ events: Span<POSIX.Kernel.Completion.Event>) {
                for index in events.indices {
                    let event = events[index]
                    #if os(Linux)
                        if note(event) { continue }
                    #endif
                    if let entry = entries.remove(forKey: event.token) {
                        if entry.cancelled && !event.result.isSuccess {
                            entry.cancel()
                        } else {
                            entry.resolve(with: event)
                        }
                    } else {
                        #if os(Linux)
                            deliver(event)
                        #endif
                    }
                }
            }
        }

        #if os(Linux)
            extension POSIX.Kernel.Completion.Actor.State {

                func note(_ event: POSIX.Kernel.Completion.Event) -> Bool {
                    guard let notice = notices.modify(forKey: event.token, { $0 }) else { return false }
                    if event.flags.contains(.notice) {
                        _ = notices.remove(forKey: event.token)
                        noticed &+= 1
                        notice.arrive()
                        return true
                    }
                    if !event.flags.contains(.more) {
                        _ = notices.remove(forKey: event.token)
                        notice.arrive()
                    }
                    return false
                }

                func deliver(_ event: POSIX.Kernel.Completion.Event) {
                    guard let series = series.modify(forKey: event.token, { $0 }) else { return }
                    if series.abandoned {
                        discard(event, of: series)
                    } else {
                        series.deliver(event)
                    }
                    if !event.flags.contains(.more) {
                        _ = self.series.remove(forKey: event.token)
                    }
                }

                func discard(_ event: POSIX.Kernel.Completion.Event, of series: POSIX.Kernel.Completion.Actor.Series) {
                    if event.buffer != nil {
                        do throws(POSIX.Kernel.Lease.Error) {
                            _ = try home.lease(event)
                        } catch {}
                    }
                    if case .accept = series.opcode, let value = event.result.value {
                        _ = POSIX.Kernel.Descriptor(_rawValue: value)
                    }
                }
            }
        #endif
    #endif
#endif
