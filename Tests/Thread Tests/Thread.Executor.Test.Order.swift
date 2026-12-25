import Synchronization

@testable import Thread

extension Thread.Executor.Test {

    final class Order: Sendable {
        // SAFETY: a Mutex, not an actor: it guards only short appends and reads of this record, none across an await; no atomic holds a collection.
        private let log = Mutex<[Int]>([])
        private let held = Atomic<Bool>(false)
        private let released = Atomic<Bool>(false)
    }

    actor Probe {
        nonisolated let executor: any SerialExecutor
        let order: Order

        init(_ executor: any SerialExecutor, order: Order) {
            self.executor = executor
            self.order = order
        }

        nonisolated var unownedExecutor: UnownedSerialExecutor {
            unsafe executor.asUnownedSerialExecutor()
        }

        func mark(_ id: Int) { order.mark(id) }

        func hold() { order.hold() }
    }
}

extension Thread.Executor.Test.Order {

    static let fairness = 16

    var ran: [Int] { log.withLock { $0 } }

    var isHeld: Bool { held.load(ordering: .acquiring) }

    func mark(_ id: Int) {
        log.withLock { $0.append(id) }
    }

    func hold() {
        held.store(true, ordering: .releasing)
        let deadline = ContinuousClock.now + .seconds(10)
        while !released.load(ordering: .acquiring) && ContinuousClock.now < deadline {}
    }

    func release() {
        released.store(true, ordering: .releasing)
    }

    static func until(_ condition: () -> Bool) async {
        let deadline = ContinuousClock.now + .seconds(10)
        while !condition() && ContinuousClock.now < deadline {
            do {
                try await Task.sleep(for: .milliseconds(1))
            } catch {
            }
        }
    }
}

extension Thread.Executor.Test.Order {

    func hold(_ start: () -> Task<Void, Never>) async -> Task<Void, Never> {
        let task = start()
        await Self.until { isHeld }
        return task
    }

    func hold(_ executor: any SerialExecutor) async -> Task<Void, Never> {
        await hold { Task { await Thread.Executor.Test.Probe(executor, order: self).hold() } }
    }

    func enqueue(
        high: Int,
        queued: () -> Int,
        start: (Int, TaskPriority) -> Task<Void, Never>
    ) async -> [Task<Void, Never>] {
        var tasks: [Task<Void, Never>] = []
        for (ids, priority) in [(0..<1, TaskPriority.background), (1..<(1 + high), TaskPriority.high)] {
            let before = queued()
            tasks += ids.map { start($0, priority) }
            await Self.until { queued() - before >= ids.count }
        }
        return tasks
    }

    func enqueue(high: Int, on executor: some SerialExecutor) async -> [Task<Void, Never>] {
        let queued = Thread.Executor.Test.Queued(executor)
        return await enqueue(
            high: high,
            queued: { queued.count },
            start: { id, priority in
                Task(priority: priority) { await Thread.Executor.Test.Probe(queued, order: self).mark(id) }
            }
        )
    }

    var isFair: Bool {
        ran.firstIndex(of: 0) == Self.fairness
    }
}
