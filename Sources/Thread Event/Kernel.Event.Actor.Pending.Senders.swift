#if Event
    import Kernel_Event

    #if !os(Windows)
        import Async_Channel
        import Ownership

        extension Kernel.Event.Actor.Pending {

            struct Senders {
                var read: [Ownership.Slot<Sender>] = []
                var write: [Ownership.Slot<Sender>] = []
                var priority: [Ownership.Slot<Sender>] = []
                var changed: [Ownership.Slot<Sender>] = []
            }
        }

        extension Kernel.Event.Actor.Pending.Senders {

            typealias Sender = Async.Channel<Kernel.Event, Never>.Sender

            static var changes: Kernel.Event.Interest {
                #if os(macOS) || os(iOS) || os(tvOS) || os(watchOS) || os(visionOS)
                    .vnode
                #else
                    []
                #endif
            }
        }

        extension Kernel.Event.Actor.Pending.Senders {

            mutating func append(
                _ sender: Ownership.Slot<Sender>,
                for interest: Kernel.Event.Interest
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

        extension Kernel.Event.Actor.Pending.Senders {

            mutating func remove(
                _ sender: Ownership.Slot<Sender>,
                for interest: Kernel.Event.Interest
            ) {
                if interest.contains(.read) {
                    if let index = read.firstIndex(where: { $0 === sender }) {
                        read.remove(at: index).take()?.finish()
                    }
                } else if interest.contains(.write) {
                    if let index = write.firstIndex(where: { $0 === sender }) {
                        write.remove(at: index).take()?.finish()
                    }
                } else if !interest.isDisjoint(with: Self.changes) {
                    if let index = changed.firstIndex(where: { $0 === sender }) {
                        changed.remove(at: index).take()?.finish()
                    }
                } else {
                    if let index = priority.firstIndex(where: { $0 === sender }) {
                        priority.remove(at: index).take()?.finish()
                    }
                }
            }
        }

        extension Kernel.Event.Actor.Pending.Senders {

            mutating func drain(
                event: Kernel.Event,
                for interest: Kernel.Event.Interest
            ) -> Kernel.Event.Interest {
                let matched = event.interest.intersection(interest)
                guard !matched.isEmpty else { return [] }
                let directed = Kernel.Event(
                    id: event.id,
                    interest: matched,
                    flags: event.flags
                )
                let senders: [Ownership.Slot<Sender>]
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
                for slot in senders {
                    guard let sender = slot.take() else { continue }
                    _ = sender.offer(directed)
                    sender.finish()
                }
                return []
            }
        }

        extension Kernel.Event.Actor.Pending.Senders {

            func closeAll() {
                for sender in read { sender.take()?.finish() }
                for sender in write { sender.take()?.finish() }
                for sender in priority { sender.take()?.finish() }
                for sender in changed { sender.take()?.finish() }
            }
        }

    #endif
#endif
