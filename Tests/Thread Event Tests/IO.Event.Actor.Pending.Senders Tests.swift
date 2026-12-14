#if Event && Completion
    import Buffer
    import Kernel
    import Memory
    import Synchronization
    import Thread
    #if !os(Windows)
        import Async_Channel
        import Testing

        @_spi(Syscall) @testable import Thread_Event
        @_spi(Syscall) @testable import Thread_Completion

        extension POSIX.Kernel.Event.Actor.Pending.Senders {
            @Suite
            struct `Test` {
                @Suite struct `Unit` {}
                @Suite struct `Edge Case` {}
                @Suite struct `Integration` {}
            }
        }

        extension POSIX.Kernel.Event.Actor.Pending.Senders.Test.Unit {
            @Test
            func `remove closes only the exact sender and preserves ordered survivors`() async throws(Async
                .Channel<POSIX.Kernel.Event>.Error)
            {
                let firstChannel = Async.Channel<POSIX.Kernel.Event>.Unbounded()
                let firstSender = firstChannel.sender
                let firstEnds = (consume firstChannel).take().ends()
                let secondChannel = Async.Channel<POSIX.Kernel.Event>.Unbounded()
                let secondSender = secondChannel.sender
                let secondEnds = (consume secondChannel).take().ends()
                var senders = POSIX.Kernel.Event.Actor.Pending.Senders()

                senders.append(firstSender, for: .read)
                senders.append(secondSender, for: .read)
                senders.remove(firstSender, for: .read)
                senders.remove(firstSender, for: .read)

                #expect(senders.read == [secondSender])
                let firstEvent = try await firstEnds.receiver.receive()
                #expect(firstEvent == nil)

                let expected = POSIX.Kernel.Event(id: POSIX.Kernel.Event.ID(UInt(0)), interest: .read, flags: [])
                senders.drain(event: expected, for: .read)

                let secondEvent = try await secondEnds.receiver.receive()
                #expect(secondEvent == expected)
                #expect(senders.read.isEmpty)
            }
        }

    #endif
#endif
