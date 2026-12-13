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

        extension Kernel.Event.Actor.Registration.Senders {
            @Suite
            struct `Test` {
                @Suite struct `Unit` {}
                @Suite struct `Edge Case` {}
                @Suite struct `Integration` {}
            }
        }

        extension Kernel.Event.Actor.Registration.Senders.Test.Unit {
            @Test
            func `remove closes only the exact sender and preserves ordered survivors`() async throws(Async
                .Channel<Kernel.Event>.Error)
            {
                let firstChannel = Async.Channel<Kernel.Event>.Unbounded()
                let firstSender = firstChannel.sender
                let firstEnds = (consume firstChannel).take().ends()
                let secondChannel = Async.Channel<Kernel.Event>.Unbounded()
                let secondSender = secondChannel.sender
                let secondEnds = (consume secondChannel).take().ends()
                var senders = Kernel.Event.Actor.Registration.Senders()

                senders.append(firstSender, for: .read)
                senders.append(secondSender, for: .read)
                senders.remove(firstSender, for: .read)
                senders.remove(firstSender, for: .read)

                #expect(senders.read == [secondSender])
                let firstEvent = try await firstEnds.receiver.receive()
                #expect(firstEvent == nil)

                let expected = Kernel.Event(id: Kernel.Event.ID(UInt(0)), interest: .read, flags: [])
                senders.drain(event: expected, for: .read)

                let secondEvent = try await secondEnds.receiver.receive()
                #expect(secondEvent == expected)
                #expect(senders.read.isEmpty)
            }
        }

    #endif
#endif
