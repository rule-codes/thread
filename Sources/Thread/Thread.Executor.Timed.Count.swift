import Synchronization

extension Thread.Executor.Timed {

    public final class Count: Sendable {
        private let ran: Atomic<Int>
        private let woke: Atomic<Int>

        public init() {
            self.ran = .init(0)
            self.woke = .init(0)
        }
    }
}

extension Thread.Executor.Timed.Count {

    public var jobs: Int { ran.load(ordering: .relaxed) }

    public var wakes: Int { woke.load(ordering: .relaxed) }

    func record(jobs count: Int) {
        guard count > 0 else { return }
        ran.add(count, ordering: .relaxed)
        woke.add(1, ordering: .relaxed)
    }
}
