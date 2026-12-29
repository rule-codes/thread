extension Thread.Timeout.Ending {
    struct State: ~Copyable {
        var waiting: CheckedContinuation<Answer?, Never>?
        var ended = Parcel()
        var done = false
    }
}
