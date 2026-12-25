#if Completion
    #if os(Windows)
        public import Byte
        import Kernel
        public import Stream
        public import Thread_Completion

        extension Kernel.Descriptor {

            public struct Reader: ~Copyable, Sendable {
                private let descriptor: Kernel.Descriptor
                private let completion: Kernel.Completion.Actor
                private let buffer: Kernel.Descriptor.Block
                private var ended = false

                public init(
                    pipe descriptor: consuming Kernel.Descriptor,
                    on completion: Kernel.Completion.Actor
                ) async throws(Kernel.Completion.Failure) {
                    do throws(Kernel.Completion.Error) {
                        try await completion.attach(descriptor)
                    } catch {
                        throw .kernel(error)
                    }
                    self.descriptor = descriptor
                    self.completion = completion
                    self.buffer = Kernel.Descriptor.Block()
                }
            }
        }

        extension Kernel.Descriptor.Reader: Stream.Reader {

            public mutating func read(into output: inout OutputSpan<Byte>) async throws(Kernel.Completion.Failure) -> Void? {
                precondition(!output.isFull, "a read needs free capacity")
                if ended { return () }
                let capacity = Swift.min(output.freeCapacity, Kernel.Descriptor.Block.capacity)
                while true {
                    let count: Int
                    do throws(Kernel.Completion.Failure) {
                        count = try await completion.submit(
                            unsafe .read(
                                address: Memory.Address(buffer.base),
                                length: Memory.Address.Count(UInt(capacity)),
                                offset: Kernel.File.Offset(0)
                            ),
                            on: descriptor
                        ) { event throws(Kernel.Completion.Failure) -> Int in
                            if let failure = event.result.failure { throw Kernel.Completion.Failure(failure) }
                            return Int(event.result.value ?? 0)
                        }
                    } catch {
                        guard error == .platform(.win32(Kernel.Descriptor.Block.brokenPipe)) else { throw error }
                        ended = true
                        return ()
                    }
                    guard count > 0 else { continue }
                    for index in 0..<count {
                        output.append(Byte(bitPattern: unsafe buffer.base.load(fromByteOffset: index, as: UInt8.self)))
                    }
                    return nil
                }
            }

            public consuming func close() async {
                _ = consume self
            }
        }
    #endif
#endif
