#if Event && Completion
    import Kernel_Event
    import Buffer
    import Memory
    import Synchronization
    import Thread
    #if !os(Windows)

        import Thread_Event

        import Thread_Completion
        @_spi(Syscall) import Kernel
        import Span

        extension Kernel.Event.Actor {

            func read(
                from fd: borrowing Kernel.Descriptor,
                into output: inout Span<Byte>.Output
            ) async throws(Kernel.Event.Failure) -> Cardinal {
                while true {
                    do throws(Kernel.IO.Read.Error) {
                        return try Kernel.IO.Read.read(fd, into: &output)
                    } catch .blocking(.wouldBlock) {
                        try await wait(on: fd, interest: .read)
                    } catch {
                        throw .right(Kernel.Event.Error(error))
                    }
                }
            }

            func write(
                to fd: borrowing Kernel.Descriptor,
                from bytes: Span<Byte>
            ) async throws(Kernel.Event.Failure) -> Cardinal {
                while true {
                    do throws(Kernel.IO.Write.Error) {
                        return try Kernel.IO.Write.write(fd, from: bytes)
                    } catch .blocking(.wouldBlock) {
                        try await wait(on: fd, interest: .write)
                    } catch {
                        throw .right(Kernel.Event.Error(error))
                    }
                }
            }

            func ready(
                from fd: borrowing Kernel.Descriptor,
                interest: Kernel.Event.Interest
            ) async throws(Kernel.Event.Failure) {
                try await wait(on: fd, interest: interest)
            }

            func close(_ fd: consuming Kernel.Descriptor) async {
                do throws(Kernel.Close.Error) {
                    try Kernel.Close.close(consume fd)
                } catch {}
            }
        }

    #endif
#endif
