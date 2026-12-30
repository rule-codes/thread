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

        final class State: Sendable {
            private let next = Atomic<UInt64>(1)
            private let count = Atomic<UInt>(0)
            #if !os(Windows)
                let home = Kernel.Lease.Home()
            #endif

            // SAFETY: a lock, not an actor: the loop's tick is synchronous and cannot await; the tick and the actor's methods run on one thread, so the lock is never waited for.
            let table = Mutex<Table>(Table())

            // SAFETY: a task's cancellation handler and the last release of a series run on any thread and must not wait; they leave a message here, and the loop's thread takes it at its next tick.
            let messages = Mutex<[Kernel.Completion.Actor.Message]>([])

            init() {}
        }
    }

    extension Kernel.Completion.Actor.State {

        var submitted: UInt { count.load(ordering: .relaxed) }

        func record() {
            count.wrappingAdd(1, ordering: .relaxed)
        }

        func token() -> Kernel.Completion.Token {
            Kernel.Completion.Token(next.wrappingAdd(1, ordering: .relaxed).oldValue)
        }

        func submit(
            _ submission: Kernel.Completion.Submission,
            to source: borrowing Mutex<Thread.Executor.Completion.Source>
        ) throws(Kernel.Completion.Error) {
            try source.withLock { source throws(Kernel.Completion.Error) in
                do throws(Kernel.Completion.Error) {
                    try source.kernel.submit(submission)
                } catch .submissionQueueFull {
                    _ = try source.kernel.flush()
                    try source.kernel.submit(submission)
                }
            }
            record()
        }

        func submit(
            _ submission: Kernel.Completion.Submission,
            to source: borrowing Mutex<Thread.Executor.Completion.Source>,
            target: borrowing Kernel.Descriptor
        ) throws(Kernel.Completion.Error) {
            try source.withLock { source throws(Kernel.Completion.Error) in
                do throws(Kernel.Completion.Error) {
                    try source.kernel.submit(submission, target: target)
                } catch .submissionQueueFull {
                    _ = try source.kernel.flush()
                    try source.kernel.submit(submission, target: target)
                }
            }
            record()
        }

        func submit(
            _ entry: consuming Kernel.Completion.Entry,
            to source: borrowing Mutex<Thread.Executor.Completion.Source>
        ) throws(Kernel.Completion.Error) {
            let id = entry.id
            let submission = entry.submission

            var submitError: Kernel.Completion.Error? = nil

            if let descriptor = entry.descriptor.take() {
                do throws(Kernel.Completion.Error) {
                    try submit(submission, to: source, target: descriptor)
                } catch let e {
                    submitError = e
                }
                entry.descriptor = consume descriptor
            } else {
                do throws(Kernel.Completion.Error) {
                    try submit(submission, to: source)
                } catch let e {
                    submitError = e
                }
            }

            if let submitError { throw submitError }

            insert(entry, for: id)
        }

        func insert(_ entry: consuming Kernel.Completion.Entry, for id: Kernel.Completion.Token) {
            var entry: Kernel.Completion.Entry? = consume entry
            table.withLock { table in
                if let entry = entry.take() { table.entries.insert(key: id, value: consume entry) }
            }
        }

        func cancel(_ target: Kernel.Completion.Token) {
            guard table.withLock({ $0.entries.modify(forKey: target, { $0.cancelled = true }) != nil }) else { return }
            submit(cancel: target)
        }

        func submit(cancel target: Kernel.Completion.Token) {
            guard let completion = table.withLock({ $0.completion }) else { return }
            let submission = Kernel.Completion.Submission(opcode: .cancel(target: target), token: token())
            do throws(Kernel.Completion.Error) {
                try submit(submission, to: completion.loop.source)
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
                    if table.withLock({ $0.note(event) }) { continue }
                #endif
                if let entry = table.withLock({ $0.entries.remove(forKey: event.token) }) {
                    if !entry.cancelled || event.result.isSuccess { entry.resolve(with: event) }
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

            func deliver(_ event: Kernel.Completion.Event) {
                let isLast = !event.flags.contains(.more)
                let found = table.withLock { table in
                    isLast
                        ? table.series.remove(forKey: event.token)
                        : table.series.modify(forKey: event.token) { $0 }
                }
                guard let series = found else { return }
                let abandoned = series.state.withLock { state in
                    guard state.abandoned else {
                        state.deliver(event)
                        return false
                    }
                    if isLast { state.finish() }
                    return true
                }
                if abandoned { discard(event, of: series) }
            }

            func cancel(_ series: Kernel.Completion.Actor.Series) {
                guard series.state.withLock({ $0.cancel() }) else { return }
                submit(cancel: series.token)
            }

            func abandon(_ series: Kernel.Completion.Actor.Series) {
                series.state.withLock { $0.abandoned = true }
                while let event = series.state.withLock({ $0.take() }) {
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
