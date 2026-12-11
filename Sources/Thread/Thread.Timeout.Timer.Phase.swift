#if canImport(Dispatch)
    import Synchronization

    extension Thread.Timeout.Timer {
        final class Phase: Sendable {
            let value = Atomic<UInt8>(Phase.armed)
        }
    }

    extension Thread.Timeout.Timer.Phase {
        static var armed: UInt8 { 0 }
        static var fired: UInt8 { 1 }
        static var cancelled: UInt8 { 2 }

        func claim(_ outcome: UInt8) -> Bool {
            value.compareExchange(expected: Self.armed, desired: outcome, ordering: .acquiringAndReleasing).exchanged
        }
    }
#endif
