#if Event
    #if !os(Windows)
        import Async_Channel

        extension POSIX.Kernel.Event.Actor.Pending {

            struct Senders {
                var read: [Async.Channel<POSIX.Kernel.Event>.Unbounded.Sender] = []
                var write: [Async.Channel<POSIX.Kernel.Event>.Unbounded.Sender] = []
                var priority: [Async.Channel<POSIX.Kernel.Event>.Unbounded.Sender] = []
                var changed: [Async.Channel<POSIX.Kernel.Event>.Unbounded.Sender] = []
            }
        }

        extension POSIX.Kernel.Event.Actor.Pending.Senders {

            static var changes: POSIX.Kernel.Event.Interest {
                #if os(macOS) || os(iOS) || os(tvOS) || os(watchOS) || os(visionOS)
                    .vnode
                #else
                    []
                #endif
            }
        }

        extension POSIX.Kernel.Event.Actor.Pending.Senders {

            mutating func append(
                _ sender: Async.Channel<POSIX.Kernel.Event>.Unbounded.Sender,
                for interest: POSIX.Kernel.Event.Interest
            ) {
                if interest.contains(.read) {
                    read.append(sender)
                } else if interest.contains(.write) {
                    write.append(sender)
                } else if !interest.isDisjoint(with: Self.changes) {
                    changed.append(sender)
                } else {
                    priority.append(sender)
                }
            }
        }

        extension POSIX.Kernel.Event.Actor.Pending.Senders {

            mutating func remove(
                _ sender: Async.Channel<POSIX.Kernel.Event>.Unbounded.Sender,
                for interest: POSIX.Kernel.Event.Interest
            ) {
                if interest.contains(.read) {
                    if let index = read.firstIndex(of: sender) {
                        read.remove(at: index).close()
                    }
                } else if interest.contains(.write) {
                    if let index = write.firstIndex(of: sender) {
                        write.remove(at: index).close()
                    }
                } else if !interest.isDisjoint(with: Self.changes) {
                    if let index = changed.firstIndex(of: sender) {
                        changed.remove(at: index).close()
                    }
                } else {
                    if let index = priority.firstIndex(of: sender) {
                        priority.remove(at: index).close()
                    }
                }
            }
        }

        extension POSIX.Kernel.Event.Actor.Pending.Senders {

            mutating func drain(
                event: POSIX.Kernel.Event,
                for interest: POSIX.Kernel.Event.Interest
            ) -> POSIX.Kernel.Event.Interest {
                let matched = event.interest.intersection(interest)
                guard !matched.isEmpty else { return [] }
                let directed = POSIX.Kernel.Event(
                    id: event.id,
                    interest: matched,
                    flags: event.flags
                )
                let senders: [Async.Channel<POSIX.Kernel.Event>.Unbounded.Sender]
                if interest.contains(.read) {
                    senders = read
                    read.removeAll()
                } else if interest.contains(.write) {
                    senders = write
                    write.removeAll()
                } else if interest == Self.changes {
                    senders = changed
                    changed.removeAll()
                } else {
                    senders = priority
                    priority.removeAll()
                }
                guard !senders.isEmpty else { return matched }
                for sender in senders {
                    do throws(Async.Channel<POSIX.Kernel.Event>.Error) {
                        try sender.send(directed)
                    } catch {

                    }
                }
                return []
            }
        }

        extension POSIX.Kernel.Event.Actor.Pending.Senders {

            func closeAll() {
                for sender in read { sender.close() }
                for sender in write { sender.close() }
                for sender in priority { sender.close() }
                for sender in changed { sender.close() }
            }
        }

    #endif
#endif
