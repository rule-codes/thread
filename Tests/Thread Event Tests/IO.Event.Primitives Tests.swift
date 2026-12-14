#if Event && Completion
    import Buffer
    import Memory
    import Synchronization
    import Thread
    #if !os(Windows)
        import Thread_Event
        import Thread_Completion
        import Kernel
        import Testing

        enum `IO.Event.Primitives Tests` {}

        extension `IO.Event.Primitives Tests` {
            @Suite(.timeLimit(.minutes(1)))
            struct `Event Primitives` {

                @Test
                func `Interest OptionSet operations`() {
                    let read: POSIX.Kernel.Event.Interest = .read
                    let write: POSIX.Kernel.Event.Interest = .write
                    let both: POSIX.Kernel.Event.Interest = [.read, .write]

                    #expect(both.contains(.read))
                    #expect(both.contains(.write))
                    #expect(!read.contains(.write))
                    #expect(read.union(write) == both)
                }

                @Test
                func `Event creation and properties`() {
                    let id = POSIX.Kernel.Event.ID(UInt(42))
                    let event = POSIX.Kernel.Event(
                        id: id,
                        interest: [.read, .write],
                        flags: [.hangup]
                    )

                    #expect(event.id == id)
                    #expect(event.interest.contains(.read))
                    #expect(event.interest.contains(.write))
                    #expect(event.flags.contains(.hangup))
                    #expect(!event.flags.contains(.error))
                }

                @Test
                func `Event.Options combinations`() {
                    let flags: POSIX.Kernel.Event.Options = [.error, .hangup]

                    #expect(flags.contains(.error))
                    #expect(flags.contains(.hangup))
                    #expect(!flags.contains(.hangup(.read)))
                }

                @Test
                func `ID equality and hashing`() {
                    let id1 = POSIX.Kernel.Event.ID(UInt(100))
                    let id2 = POSIX.Kernel.Event.ID(UInt(100))
                    let id3 = POSIX.Kernel.Event.ID(UInt(200))

                    #expect(id1 == id2)
                    #expect(id1 != id3)
                    #expect(id1.hashValue == id2.hashValue)
                }

                @Test
                func `Token creation and ID access`() {
                    let _ = POSIX.Kernel.Event.ID(UInt(42))

                }

                @Test
                func `Error descriptions`() {
                    let platformError = POSIX.Kernel.Event.Error.platform(.posix(22))
                    let invalidDesc = POSIX.Kernel.Event.Error.invalidDescriptor
                    let writeClosed = POSIX.Kernel.Event.Error.writeClosed

                    #expect(platformError.description.contains("Platform"))
                    #expect(invalidDesc.description.contains("Invalid"))
                    #expect(writeClosed.description.contains("closed"))
                }
            }
        }

    #endif
#endif
