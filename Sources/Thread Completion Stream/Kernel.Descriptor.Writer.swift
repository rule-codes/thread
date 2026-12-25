#if Completion
    #if os(Windows)
        public import Byte
        import Kernel
        public import Stream
        public import Thread_Completion

        extension Kernel.Descriptor {

            public struct Writer: ~Copyable, Sendable {
                private let descriptor: Kernel.Descriptor
                private let completion: Kernel.Completion.Actor
                private let buffer: Kernel.Descriptor.Block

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

        extension Kernel.Descriptor.Writer: Stream.Writer {

            public mutating func write(_ bytes: Span<Byte>) async throws(Kernel.Completion.Failure) {
                var written = 0
                while written < bytes.count {
                    let length = Swift.min(bytes.count - written, Kernel.Descriptor.Block.capacity)
                    for index in 0..<length {
                        unsafe buffer.base.storeBytes(
                            of: UInt8(bitPattern: bytes[written + index]),
                            toByteOffset: index,
                            as: UInt8.self
                        )
                    }
                    var sent = 0
                    while sent < length {
                        sent += try await completion.submit(
                            unsafe .write(
                                address: Memory.Address(buffer.base + sent),
                                length: Memory.Address.Count(UInt(length - sent)),
                                offset: Kernel.File.Offset(0)
                            ),
                            on: descriptor
                        ) { event throws(Kernel.Completion.Failure) -> Int in
                            if let failure = event.result.failure { throw Kernel.Completion.Failure(failure) }
                            return Int(event.result.value ?? 0)
                        }
                    }
                    written += length
                }
            }

            public consuming func finish(_ bytes: Span<Byte>, _ end: Void) async throws(Kernel.Completion.Failure) {
                try await write(bytes)
                await close()
            }

            public consuming func close() async {
                _ = consume self
            }
        }
    #endif
#endif
