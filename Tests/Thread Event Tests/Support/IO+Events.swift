#if Event && Completion
    import Buffer
    import Kernel
    import Memory
    import Synchronization
    import Thread
    #if !os(Windows)

        import Thread_Event

        import Thread_Completion

        extension IO where Capabilities == Basic.Capabilities {

            static func events(on actor: POSIX.Kernel.Event.Actor) -> IO<Basic.Capabilities> {
                let capabilities = Basic.Capabilities(
                    read: { fd, buf throws(Basic.Error) -> Cardinal in
                        do throws(POSIX.Kernel.Event.Failure) {
                            return try await actor.read(from: fd, into: &buf)
                        } catch {
                            throw Basic.Error(error)
                        }
                    },
                    write: { fd, buf throws(Basic.Error) -> Cardinal in
                        do throws(POSIX.Kernel.Event.Failure) {
                            return try await actor.write(to: fd, from: buf)
                        } catch {
                            throw Basic.Error(error)
                        }
                    },
                    close: { fd in
                        await actor.close(consume fd)
                    },
                    ready: { fd, interest throws(Basic.Error) in
                        do throws(POSIX.Kernel.Event.Failure) {
                            try await actor.ready(from: fd, interest: interest)
                        } catch {
                            throw Basic.Error(error)
                        }
                    }
                )
                let runner = Self.Runner(
                    actor: actor,
                    shutdown: {

                    }
                )
                return IO(capabilities: capabilities, runner: runner)
            }

            static func events() throws(POSIX.Kernel.Event.Failure) -> IO<Basic.Capabilities> {
                events(on: try POSIX.Kernel.Event.Actor.shared())
            }
        }

    #endif
#endif
