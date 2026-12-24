#if Event
    #if !os(Windows)
        public import Kernel_Event
        public import Byte
        import Kernel
        public import Stream
        public import Thread_Event

        extension Kernel.Descriptor {

            public struct Writer: ~Copyable, Sendable {
                let registration: Kernel.Event.Registration

                public init(
                    _ descriptor: consuming Kernel.Descriptor,
                    on events: Kernel.Event.Actor
                ) async throws(Kernel.Event.Failure) {
                    self.registration = try await events.register(descriptor, for: .write)
                }
            }
        }

        extension Kernel.Descriptor.Writer: Stream.Writer {

            public mutating func write(_ bytes: Span<Byte>) async throws(Kernel.Event.Failure) {
                try await registration.write(bytes)
            }

            public consuming func finish(_ bytes: Span<Byte>, _ end: Void) async throws(Kernel.Event.Failure) {
                try await registration.write(bytes)
                await close()
            }

            public consuming func close() async {
                let last = registration
                _ = consume self
                await Kernel.Event.Registration.close(consume last)
            }
        }
    #endif
#endif
