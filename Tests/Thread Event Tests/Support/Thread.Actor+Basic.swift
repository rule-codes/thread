#if Event && Completion
    import Buffer
    import Thread_Event
    import Thread_Completion
    import Kernel
    import Kernel_Thread
    import Memory
    import Span
    import Synchronization
    import Thread

    extension Thread.Actor {

        func read(
            from descriptor: borrowing Kernel.Descriptor,
            into output: inout Span<Byte>.Output
        ) throws(Basic.Error) -> Cardinal {
            do throws(Kernel.IO.Read.Error) {
                return try Kernel.IO.Read.read(descriptor, into: &output)
            } catch {
                throw Basic.Error(error)
            }
        }

        func write(
            to descriptor: borrowing Kernel.Descriptor,
            from bytes: Span<Byte>
        ) throws(Basic.Error) -> Cardinal {
            do throws(Kernel.IO.Write.Error) {
                return try Kernel.IO.Write.write(descriptor, from: bytes)
            } catch {
                throw Basic.Error(error)
            }
        }

        func close(_ descriptor: consuming Kernel.Descriptor) {
            do throws(Kernel.Close.Error) {
                try Kernel.Close.close(consume descriptor)
            } catch {

            }
        }

        var id: Kernel.Thread.ID { Kernel.Thread.ID.current }
    }
#endif
