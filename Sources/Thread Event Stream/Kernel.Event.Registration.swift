#if Event
    #if !os(Windows)
        public import Kernel_Event
        public import Byte
        import Kernel
        public import Thread_Event

        extension Kernel.Event.Registration {

            public func read(into output: inout OutputSpan<Byte>) async throws(Kernel.Event.Failure) -> Void? {
                precondition(!output.isFull, "a read needs free capacity")
                let count = try await perform(for: .read) { descriptor throws(Kernel.Event.Failure) -> Cardinal? in
                    do throws(Kernel.IO.Read.Error) {
                        return try Kernel.IO.Read.read(descriptor, into: &output)
                    } catch .blocking(.wouldBlock) {
                        return nil
                    } catch {
                        throw .right(Kernel.Event.Error(error))
                    }
                }
                return count == .zero ? () : nil
            }

            public func write(_ bytes: Span<Byte>) async throws(Kernel.Event.Failure) {
                var rest = bytes
                while !rest.isEmpty {
                    let count = try await perform(for: .write) { descriptor throws(Kernel.Event.Failure) -> Cardinal? in
                        do throws(Kernel.IO.Write.Error) {
                            return try Kernel.IO.Write.write(descriptor, from: rest)
                        } catch .blocking(.wouldBlock) {
                            return nil
                        } catch {
                            throw .right(Kernel.Event.Error(error))
                        }
                    }
                    rest = rest.extracting(droppingFirst: Int(clamping: count))
                }
            }
        }
    #endif
#endif
