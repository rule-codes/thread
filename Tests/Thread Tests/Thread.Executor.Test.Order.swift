import Synchronization

@testable import Thread

extension Thread.Executor.Test {

    final class Order: Sendable {
        // SAFETY: a Mutex, not an actor: it guards only short appends and reads of this record, none across an await; no atomic holds a collection.
        private let log = Mutex<[Int]>([])
        private let held = Thread.Gate()
        private let released = Thread.Gate()
        private let marked = Thread.Gate()
        let changes = Thread.Executor.Test.Changes()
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

    var isHeld: Bool { held.isOpen }

    func mark(_ id: Int) {
        log.withLock { $0.append(id) }
        marked.open()
        changes.changed()
    }

    func hold() {
        held.open()
        changes.changed()
        released.wait()
    }

    func release() {
        released.open()
    }

    static func until<Source: _Concurrency.Clock<Duration>>(polling clock: Source, _ condition: () -> Bool) async {
        while !condition() && !Task.isCancelled {
            do { try await clock.sleep(for: .milliseconds(1)) } catch {}
        }
    }
}

extension Thread.Executor.Test.Order {

    func awaitHold() {
        held.wait()
    }

    func awaitMark() {
        marked.wait()
    }

    func hold(_ start: () -> Task<Void, Never>) async -> Task<Void, Never> {
        let task = start()
        await changes.until { isHeld }
        return task
    }

    func hold(_ executor: any SerialExecutor) async -> Task<Void, Never> {
        await hold { Task { await Thread.Executor.Test.Probe(executor, order: self).hold() } }
    }

    func enqueue(
        high: Int,
        queued: () -> Int,
        changes queue: Thread.Executor.Test.Changes,
        start: (Int, TaskPriority) -> Task<Void, Never>
    ) async -> [Task<Void, Never>] {
        var tasks: [Task<Void, Never>] = []
        for (ids, priority) in [(0..<1, TaskPriority.background), (1..<(1 + high), TaskPriority.high)] {
            let before = queued()
            tasks += ids.map { start($0, priority) }
            await queue.until { queued() - before >= ids.count }
        }
        return tasks
    }

    func enqueue(high: Int, on executor: some SerialExecutor) async -> [Task<Void, Never>] {
        let queued = Thread.Executor.Test.Queued(executor)
        return await enqueue(
            high: high,
            queued: { queued.count },
            changes: queued.changes,
            start: { id, priority in
                Task(priority: priority) { await Thread.Executor.Test.Probe(queued, order: self).mark(id) }
            }
        )
    }

    var isFair: Bool {
        ran.firstIndex(of: 0) == Self.fairness
    }
}
