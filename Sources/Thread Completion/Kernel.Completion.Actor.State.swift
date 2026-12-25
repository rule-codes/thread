#if Completion
    @_spi(Syscall) import Kernel
    import Kernel_Completion
    import Dictionary
    import Hash_Table_Indexed
    import Memory
    import Synchronization
    import Thread
    import Thread_Lease

    extension Kernel.Completion.Actor {

        // SAFETY: only the completion thread touches it: the loop's tick runs there, and so does every method of the actor, whose executor is that loop.
        final class State: @unchecked Sendable {
            var entries: Registry = Registry()
            var next: UInt64 = 1
            var submitted: UInt = 0
            var reserve: Kernel.Lease.Reserve?
            #if !os(Windows)
                let home = Kernel.Lease.Home()
                var group: Kernel.Completion.Buffer.Group = .none
            #endif
            #if os(Linux)
                var series: Streams = Streams()
                var notices: Notices = Notices()
                var noticed: UInt = 0
            #endif
            weak var completion: Thread.Executor.Completion?

            // SAFETY: a task's cancellation handler and the last release of a series run on any thread and must not wait; they leave a message here, and the loop's thread takes it at its next tick.
            let messages = Mutex<[Kernel.Completion.Actor.Message]>([])

            init() {}
        }
    }

    extension Kernel.Completion.Actor.State {

        // swift-format-ignore: UseShorthandTypeNames
        typealias Registry = Dictionary::Dictionary<  // swiftlint:disable:this syntactic_sugar
            Kernel.Completion.Token, Kernel.Completion.Entry
        >
    }

    #if os(Linux)
        extension Kernel.Completion.Actor.State {

            // swift-format-ignore: UseShorthandTypeNames
            typealias Streams = Dictionary::Dictionary<  // swiftlint:disable:this syntactic_sugar
                Kernel.Completion.Token, Kernel.Completion.Actor.Series
            >

            // swift-format-ignore: UseShorthandTypeNames
            typealias Notices = Dictionary::Dictionary<  // swiftlint:disable:this syntactic_sugar
                Kernel.Completion.Token, Kernel.Completion.Actor.Notice
            >
        }
    #endif

    extension Kernel.Completion.Actor.State {

        func token() -> Kernel.Completion.Token {
            let raw = next
            next &+= 1
            return Kernel.Completion.Token(raw)
        }

        func submit(
            _ submission: Kernel.Completion.Submission,
            to kernel: borrowing Kernel.Completion
        ) throws(Kernel.Completion.Error) {
            do throws(Kernel.Completion.Error) {
                try kernel.submit(submission)
            } catch .submissionQueueFull {
                _ = try kernel.flush()
                try kernel.submit(submission)
            }
            submitted &+= 1
        }

        func submit(
            _ submission: Kernel.Completion.Submission,
            to kernel: borrowing Kernel.Completion,
            target: borrowing Kernel.Descriptor
        ) throws(Kernel.Completion.Error) {
            do throws(Kernel.Completion.Error) {
                try kernel.submit(submission, target: target)
            } catch .submissionQueueFull {
                _ = try kernel.flush()
                try kernel.submit(submission, target: target)
            }
            submitted &+= 1
        }

        func submit(
            _ entry: consuming Kernel.Completion.Entry,
            to kernel: borrowing Kernel.Completion
        ) throws(Kernel.Completion.Error) {
            let id = entry.id
            let submission = entry.submission

            var submitError: Kernel.Completion.Error? = nil

            if let descriptor = entry.descriptor.take() {
                do throws(Kernel.Completion.Error) {
                    try submit(submission, to: kernel, target: descriptor)
                } catch let e {
                    submitError = e
                }
                entry.descriptor = consume descriptor
            } else {
                do throws(Kernel.Completion.Error) {
                    try submit(submission, to: kernel)
                } catch let e {
                    submitError = e
                }
            }

            if let err = submitError {
                entry.cancel()
                throw err
            }

            entries.insert(key: id, value: consume entry)
        }

        func cancel(_ target: Kernel.Completion.Token) {
            guard entries.modify(forKey: target, { $0.cancelled = true }) != nil else { return }
            submit(cancel: target)
        }

        func submit(cancel target: Kernel.Completion.Token) {
            guard let completion else { return }
            let submission = Kernel.Completion.Submission(opcode: .cancel(target: target), token: token())
            do throws(Kernel.Completion.Error) {
                try submit(submission, to: completion.kernel)
            } catch {
            }
        }

        func receive() {
            var taken: [Kernel.Completion.Actor.Message] = []
            messages.withLock { swap(&taken, &$0) }
            for message in taken {
                switch message {
                case .cancel(let token):
                    cancel(token)

                #if os(Linux)
                    case .stop(let series):
                        cancel(series)

                    case .abandon(let series):
                        abandon(series)
                #endif
                }
            }
        }

        func dispatch(_ events: Span<Kernel.Completion.Event>) {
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
        extension Kernel.Completion.Actor.State {

            func note(_ event: Kernel.Completion.Event) -> Bool {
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

            func deliver(_ event: Kernel.Completion.Event) {
                guard let series = series.modify(forKey: event.token, { $0 }) else { return }
                if series.abandoned {
                    discard(event, of: series)
                    if !event.flags.contains(.more) { series.finish() }
                } else {
                    series.deliver(event)
                }
                if !event.flags.contains(.more) {
                    _ = self.series.remove(forKey: event.token)
                }
            }

            func cancel(_ series: Kernel.Completion.Actor.Series) {
                guard !series.delivered, !series.cancelled else { return }
                series.cancelled = true
                submit(cancel: series.token)
            }

            func abandon(_ series: Kernel.Completion.Actor.Series) {
                series.abandoned = true
                while let event = series.take() {
                    discard(event, of: series)
                }
                cancel(series)
            }

            func discard(_ event: Kernel.Completion.Event, of series: Kernel.Completion.Actor.Series) {
                if event.buffer != nil {
                    do throws(Kernel.Lease.Error) {
                        _ = try home.lease(event)
                    } catch {}
                }
                if case .accept = series.opcode, let value = event.result.value {
                    _ = Kernel.Descriptor(_rawValue: value)
                }
            }
        }
    #endif
#endif
