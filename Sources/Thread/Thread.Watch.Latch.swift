import Synchronization

extension Thread.Watch {
    final class Latch: Sendable {
        let ended = Thread.Gate()
        // SAFETY: a lock, because ending is synchronous and the watch thread has no task to await an actor from.
        private let sending = Mutex<Void>(())
    }
}

extension Thread.Watch.Latch {
    func end() {
        sending.withLock { _ in ended.open() }
    }

    func unlessEnded<Sent>(_ send: () -> Sent) -> Sent? {
        sending.withLock { _ in ended.isOpen ? nil : send() }
    }
}
