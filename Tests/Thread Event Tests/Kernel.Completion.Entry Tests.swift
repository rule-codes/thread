#if Event && Completion
    #if !os(Windows)
        import Kernel_Completion
        import Testing
        import Thread_Completion

        @Suite
        struct `Kernel.Completion.Entry Tests` {

            enum Ending: CaseIterable {
                case resolved
                case cancelled
                case dropped
            }

            @Test(arguments: Ending.allCases)
            func `an entry resumes its task once, with an event only when it was resolved`(_ ending: Ending) async {
                let event = Kernel.Completion.Event(token: 3, result: .init(rawValue: 7))

                let received = await unsafe withUnsafeContinuation {
                    (continuation: UnsafeContinuation<Kernel.Completion.Event?, Never>) in
                    let entry = unsafe Kernel.Completion.Entry(
                        submission: .init(opcode: .noOperation, token: 3),
                        descriptor: nil,
                        continuation: continuation
                    )
                    switch ending {
                    case .resolved: entry.resolve(with: event)
                    case .cancelled: entry.cancel()
                    case .dropped: _ = consume entry
                    }
                }

                #expect(received == (ending == .resolved ? event : nil))
            }
        }
    #endif
#endif
