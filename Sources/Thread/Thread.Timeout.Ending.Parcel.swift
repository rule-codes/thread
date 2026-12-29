import Synchronization

extension Thread.Timeout.Ending {
    // SAFETY: a lock, because the hand-over is synchronous; the compiler checks that the answer enters and leaves as `sending`, and only the taker ever holds the lock.
    struct Parcel: ~Copyable, Sendable {
        private let answer: Mutex<Answer??>

        init() {
            self.answer = Mutex(nil)
        }

        init(_ answer: consuming sending Answer?) {
            self.answer = Mutex(.some(answer))
        }
    }
}

extension Thread.Timeout.Ending.Parcel {
    func take() -> sending Answer?? {
        answer.withLock { $0.take() }
    }
}
