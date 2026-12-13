#if Event && Completion
    import Buffer
    import Thread_Event
    import Thread_Completion
    import Kernel
    import Memory
    import Synchronization
    import Thread

    extension IO where Capabilities == Basic.Capabilities {

        static func blocking() -> IO<Basic.Capabilities> {
            blocking(on: Basic._sharedBlockingExecutors.next())
        }

        static func blocking(on executor: Thread::Thread.Executor) -> IO<Basic.Capabilities> {
            let actor = Thread::Thread.Actor(executor: executor)
            let capabilities = Basic.Capabilities(
                read: { fd, buf throws(Basic.Error) -> Cardinal in
                    try await actor.read(from: fd, into: &buf)
                },
                write: { fd, buf throws(Basic.Error) -> Cardinal in
                    try await actor.write(to: fd, from: buf)
                },
                close: { fd in
                    await actor.close(consume fd)
                },
                ready: { _, _ throws(Basic.Error) in

                }
            )
            let runner = Self.Runner(
                actor: actor,
                shutdown: {

                }
            )
            return IO(capabilities: capabilities, runner: runner)
        }
    }

    extension Basic {

        internal static let _sharedBlockingExecutors: Thread::Thread.Executor.Sharded = .init()
    }
#endif
