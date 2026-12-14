#if Event && Completion
    import Buffer
    import Memory
    import Synchronization
    import Thread
    #if !os(Windows)

        import Thread_Event

        import Thread_Completion
        @_spi(Syscall) import Kernel
        import Span

        extension POSIX.Kernel.Event.Actor {

            func read(
                from fd: borrowing POSIX.Kernel.Descriptor,
                into output: inout Span<Byte>.Output
            ) async throws(POSIX.Kernel.Event.Failure) -> Cardinal {
                while true {
                    do throws(POSIX.Kernel.IO.Read.Error) {
                        return try POSIX.Kernel.IO.Read.read(fd, into: &output)
                    } catch .blocking(.wouldBlock) {
                        try await wait(on: fd, interest: .read)
                    } catch {
                        throw .right(POSIX.Kernel.Event.Error(error))
                    }
                }
            }

            func write(
                to fd: borrowing POSIX.Kernel.Descriptor,
                from bytes: Span<Byte>
            ) async throws(POSIX.Kernel.Event.Failure) -> Cardinal {
                while true {
                    do throws(POSIX.Kernel.IO.Write.Error) {
                        return try POSIX.Kernel.IO.Write.write(fd, from: bytes)
                    } catch .blocking(.wouldBlock) {
                        try await wait(on: fd, interest: .write)
                    } catch {
                        throw .right(POSIX.Kernel.Event.Error(error))
                    }
                }
            }

            func ready(
                from fd: borrowing POSIX.Kernel.Descriptor,
                interest: POSIX.Kernel.Event.Interest
            ) async throws(POSIX.Kernel.Event.Failure) {
                try await wait(on: fd, interest: interest)
            }

            func close(_ fd: consuming POSIX.Kernel.Descriptor) async {
                do throws(POSIX.Kernel.Close.Error) {
                    try POSIX.Kernel.Close.close(consume fd)
                } catch {}
            }
        }

    #endif
#endif
