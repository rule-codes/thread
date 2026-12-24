#if Event
    #if !os(Windows)
        public import Kernel_Event
        public import Byte
        import Kernel
        public import Stream
        public import Thread_Event

        extension Kernel.Descriptor {

            public struct Reader: ~Copyable, Sendable {
                let registration: Kernel.Event.Registration
                private var ended = false

                public init(
                    _ descriptor: consuming Kernel.Descriptor,
                    on events: Kernel.Event.Actor
                ) async throws(Kernel.Event.Failure) {
                    self.registration = try await events.register(descriptor, for: .read)
                }
            }
        }

        extension Kernel.Descriptor.Reader: Stream.Reader {

            public mutating func read(into output: inout OutputSpan<Byte>) async throws(Kernel.Event.Failure) -> Void? {
                if ended { return () }
                let end: Void? = try await registration.read(into: &output)
                ended = end != nil
                return end
            }

            public consuming func close() async {
                let last = registration
                _ = consume self
                await Kernel.Event.Registration.close(consume last)
            }
        }
    #endif
#endif
