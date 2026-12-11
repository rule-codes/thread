#if canImport(Dispatch)
    extension Thread.Timeout.Ending {
        struct State {
            var waiting: CheckedContinuation<Answer?, Never>?
            var ended: Parcel?
            var done = false
        }
    }
#endif
