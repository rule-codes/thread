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
                #if os(macOS) || os(iOS) || os(tvOS) || os(watchOS) || os(visionOS)
                    var changed: [Ownership.Slot<Sender>] = []
                #endif
            }
        }

        extension Kernel.Event.Actor.Pending.Senders {

            typealias Sender = Async.Channel<Kernel.Event, Never>.Sender

            mutating func append(
                _ sender: Ownership.Slot<Sender>,
                for interest: Kernel.Event.Interest
            ) {
                modify(interest) { $0.append(sender) }
            }

            mutating func remove(
                _ sender: Ownership.Slot<Sender>,
                for interest: Kernel.Event.Interest
            ) {
                modify(interest) { $0.removeAll { $0 === sender } }
                sender.take()?.finish()
            }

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
                var senders: [Ownership.Slot<Sender>] = []
                modify(interest) { swap(&senders, &$0) }
                guard !senders.isEmpty else { return matched }
                for slot in senders {
                    if let sender = slot.take() {
                        _ = sender.offer(directed)
                        sender.finish()
                    }
                }
                return []
            }

            func closeAll() {
                for sender in read { sender.take()?.finish() }
                for sender in write { sender.take()?.finish() }
                for sender in priority { sender.take()?.finish() }
                #if os(macOS) || os(iOS) || os(tvOS) || os(watchOS) || os(visionOS)
                    for sender in changed { sender.take()?.finish() }
                #endif
            }

            private mutating func modify(
                _ interest: Kernel.Event.Interest,
                _ body: (inout [Ownership.Slot<Sender>]) -> Void
            ) {
                if interest.contains(.read) { return body(&read) }
                if interest.contains(.write) { return body(&write) }
                #if os(macOS) || os(iOS) || os(tvOS) || os(watchOS) || os(visionOS)
                    if !interest.isDisjoint(with: .vnode) { return body(&changed) }
                #endif
                body(&priority)
            }
        }

    #endif
#endif
