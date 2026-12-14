#if Event && Completion
    import Buffer
    import Thread_Event
    import Thread_Completion
    import Kernel
    import Memory
    import Span
    import Synchronization
    import Thread

    extension Thread.Actor {

        func read(
            from descriptor: borrowing POSIX.Kernel.Descriptor,
            into output: inout Span<Byte>.Output
        ) throws(Basic.Error) -> Cardinal {
            do throws(POSIX.Kernel.IO.Read.Error) {
                return try POSIX.Kernel.IO.Read.read(descriptor, into: &output)
            } catch {
                throw Basic.Error(error)
            }
        }

        func write(
            to descriptor: borrowing POSIX.Kernel.Descriptor,
            from bytes: Span<Byte>
        ) throws(Basic.Error) -> Cardinal {
            do throws(POSIX.Kernel.IO.Write.Error) {
                return try POSIX.Kernel.IO.Write.write(descriptor, from: bytes)
            } catch {
                throw Basic.Error(error)
            }
        }

        func close(_ descriptor: consuming POSIX.Kernel.Descriptor) {
            do throws(POSIX.Kernel.Close.Error) {
                try POSIX.Kernel.Close.close(consume descriptor)
            } catch {

            }
        }

        var id: POSIX.Kernel.Thread.ID { POSIX.Kernel.Thread.ID.current }
    }
#endif
