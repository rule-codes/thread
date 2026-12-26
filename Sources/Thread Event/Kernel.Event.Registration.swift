#if Event
    #if !os(Windows)
        public import Kernel_Event
        import Kernel
        import Synchronization

        extension Kernel.Event {

            public final class Registration: Sendable {
                let entry: Entry
                let events: Actor

                init(entry: Entry, events: Actor) {
                    self.entry = entry
                    self.events = events
                }

                deinit {
                    events.remove(entry.id)
                }
            }
        }

        extension Kernel.Event.Registration {

            public var descriptor: Kernel.Descriptor {
                _read { yield entry.descriptor }
            }

            public func perform<Value: ~Copyable>(
                for interest: Kernel.Event.Interest,
                _ attempt: (borrowing Kernel.Descriptor) throws(Kernel.Event.Failure) -> Value?
            ) async throws(Kernel.Event.Failure) -> Value {
                while true {
                    guard !Task.isCancelled, !isCancelled else { throw .left(.cancelled) }
                    let seen = entry.count.load(ordering: .acquiring)
                    if let value = try attempt(entry.descriptor) { return value }
                    try await events.wait(for: interest, on: entry, since: seen)
                }
            }

            public func wait(for interest: Kernel.Event.Interest) async throws(Kernel.Event.Failure) {
                try await events.wait(next: interest, on: entry)
            }

            public var isCancelled: Bool { entry.cancelled.load(ordering: .acquiring) }

            public func cancel() {
                guard !entry.cancelled.exchange(true, ordering: .acquiringAndReleasing) else { return }
                events.cancel(entry.id)
            }
        }
    #endif
#endif

#if Event
    #if !os(Windows)
        extension Kernel.Event.Registration {

            public static func close(_ registration: consuming Kernel.Event.Registration) async {
                let events = registration.events
                _ = consume registration
                await events.settle()
            }
        }
    #endif
#endif
