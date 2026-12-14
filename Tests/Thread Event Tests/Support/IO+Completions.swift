#if Event && Completion
    import Buffer
    import Kernel
    import Memory
    import Synchronization
    import Thread
    #if !os(Windows)

        import Thread_Event

        import Thread_Completion
        import Kernel_Completion

        extension IO where Capabilities == Basic.Capabilities {

            static func completions(on actor: POSIX.Kernel.Completion.Actor) -> IO<Basic.Capabilities> {
                let capabilities = Basic.Capabilities(
                    read: { fd, buf throws(Basic.Error) -> Cardinal in
                        do throws(POSIX.Kernel.Completion.Failure) {
                            return try await actor.read(from: fd, into: &buf)
                        } catch {
                            throw Basic.Error(error)
                        }
                    },
                    write: { fd, buf throws(Basic.Error) -> Cardinal in
                        do throws(POSIX.Kernel.Completion.Failure) {
                            return try await actor.write(to: fd, from: buf)
                        } catch {
                            throw Basic.Error(error)
                        }
                    },
                    close: { fd in
                        await actor.close(consume fd)
                    },
                    ready: { fd, interest throws(Basic.Error) in
                        do throws(POSIX.Kernel.Completion.Failure) {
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

            static func completions() throws(POSIX.Kernel.Completion.Error) -> IO<Basic.Capabilities> {
                completions(on: try POSIX.Kernel.Completion.Actor.shared())
            }
        }

    #endif
#endif
