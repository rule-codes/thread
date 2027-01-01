#if Event && Completion
    import Kernel_Event
    import Buffer
    import Kernel
    import Memory
    import Synchronization
    import Thread
    #if !os(Windows)
        import Async_Channel
        import Ownership
        import Standard_Library_Extensions_Test_Support
        import Testing

        @_spi(Syscall) @testable import Thread_Event
        @_spi(Syscall) @testable import Thread_Completion

        extension Kernel.Event.Actor.Pending.Senders {
            @Suite
            struct `Test` {
                @Suite struct `Unit` {}
                @Suite struct `Edge Case` {}
                @Suite struct `Integration` {}
            }
        }

        extension Kernel.Event.Actor.Pending.Senders.Test.Unit {
            @Test(.hang)
            func `remove closes only the exact sender and preserves ordered survivors`() async throws(Async
                .Channel<Kernel.Event, Never>.Interruption)
            {
                let first = Async.Channel<Kernel.Event, Never>.ends(capacity: 1)
                let firstSender = Ownership.Slot(first.sender)
                var firstReceiver = first.receiver
                let second = Async.Channel<Kernel.Event, Never>.ends(capacity: 1)
                let secondSender = Ownership.Slot(second.sender)
                var secondReceiver = second.receiver
                var senders = Kernel.Event.Actor.Pending.Senders()

                senders.append(firstSender, for: .read)
                senders.append(secondSender, for: .read)
                senders.remove(firstSender, for: .read)
                senders.remove(firstSender, for: .read)

                #expect(senders.read.count == 1)
                #expect(senders.read.first === secondSender)
                let firstEvent = try await firstReceiver.next()
                #expect(firstEvent == nil)

                let expected = Kernel.Event(id: Kernel.Event.ID(UInt(0)), interest: .read, flags: [])
                #expect(senders.drain(event: expected, for: .read).isEmpty)

                let secondEvent = try await secondReceiver.next()
                #expect(secondEvent == expected)
                #expect(senders.read.isEmpty)
            }

            @Test(.hang, arguments: [Kernel.Event.Interest.read, .write, .priority])
            func `each interest has its own senders, which an event, a removal and a close end`(
                _ interest: Kernel.Event.Interest
            ) async throws(Async.Channel<Kernel.Event, Never>.Interruption) {
                let delivered = Async.Channel<Kernel.Event, Never>.ends(capacity: 1)
                let removed = Async.Channel<Kernel.Event, Never>.ends(capacity: 1)
                let closed = Async.Channel<Kernel.Event, Never>.ends(capacity: 1)
                let first = Ownership.Slot(delivered.sender)
                let second = Ownership.Slot(removed.sender)
                let third = Ownership.Slot(closed.sender)
                var receiver = delivered.receiver
                var cut = removed.receiver
                var last = closed.receiver
                let other: Kernel.Event.Interest = interest == .read ? .write : .read
                let event = Kernel.Event(id: Kernel.Event.ID(UInt(0)), interest: interest, flags: [])
                var senders = Kernel.Event.Actor.Pending.Senders()

                senders.append(first, for: interest)
                #expect(senders.drain(event: event, for: other).isEmpty)
                #expect(senders.drain(event: event, for: interest).isEmpty)
                let got = try await receiver.next()
                #expect(got == event)
                #expect(senders.drain(event: event, for: interest) == interest)

                senders.append(second, for: interest)
                senders.remove(second, for: interest)
                let end = try await cut.next()
                #expect(end == nil)
                #expect(senders.drain(event: event, for: interest) == interest)

                senders.append(third, for: interest)
                senders.closeAll()
                let final = try await last.next()
                #expect(final == nil)
            }

            @Test
            func `an event to write leaves a sender that waits for priority, and is kept for one claim`() {
                let ends = Async.Channel<Kernel.Event, Never>.ends(capacity: 1)
                let sender = Ownership.Slot(ends.sender)
                var pending = Kernel.Event.Actor.Pending()
                pending.senders.append(sender, for: .priority)

                pending.signal(Kernel.Event(id: Kernel.Event.ID(UInt(0)), interest: .write, flags: []))

                #expect(pending.senders.priority.first === sender)
                #expect(pending.latched == .write)
                let claims = [pending.claim(.write), pending.claim(.write)]
                #expect(claims == [true, false])
                pending.senders.closeAll()
            }

            @Test
            func `drain gives back the matched interest when no sender waits`() {
                var senders = Kernel.Event.Actor.Pending.Senders()
                let event = Kernel.Event(id: Kernel.Event.ID(UInt(0)), interest: [.read, .write], flags: [])

                #expect(senders.drain(event: event, for: .read) == .read)
                #expect(senders.drain(event: event, for: .priority).isEmpty)
            }
        }

    #endif
#endif
