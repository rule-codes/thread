import CPU
import Executor
import Stack_Atomic
import Synchronization

extension Thread.Executor {

    final class Donated: Sendable {
        let name: StaticString

        private let inbox: Thread.Executor.Wait.Inbox
        private let draining: Atomic<Bool>
        private let closed: Atomic<Bool>
        private let stopped: Atomic<Bool>
        private let running: Atomic<Bool>
        // swift-linter:disable:next lock without reason
        // REASON: the queue outlives one run(until:); only the one thread that runs it takes the lock, never around a job, so it is not contended.
        private let queue: Mutex<Executor.Job.Priority>

        init(name: StaticString) {
            self.name = name
            self.inbox = .init()
            self.draining = .init(false)
            self.closed = .init(false)
            self.stopped = .init(false)
            self.running = .init(false)
            self.queue = .init(.init())
        }
    }
}

extension Thread.Executor.Donated {

    func push(_ job: UnownedJob) {
        if inbox.push(job) { return }
        preconditionFailure(
            "\(name).enqueue(_:) after shutdown() closed its inbox: the job cannot run on the executor's thread"
        )
    }

    func run(until condition: () -> Bool, as owner: some SerialExecutor) {
        let entered = running.compareExchange(
            expected: false,
            desired: true,
            ordering: .sequentiallyConsistent
        ).exchanged
        precondition(entered, "\(name): run() is already running, nested or on another thread")
        stopped.store(false, ordering: .sequentiallyConsistent)
        loop(until: condition, as: owner)
        running.store(false, ordering: .sequentiallyConsistent)
        drainIfIdle(as: owner)
    }

    private func loop(until condition: () -> Bool, as owner: some SerialExecutor) {
        let previous = Thread.Executor.Current.slot.value
        Thread.Executor.Current.slot.value = owner
        defer { Thread.Executor.Current.slot.value = previous }

        while !closed.load(ordering: .sequentiallyConsistent) {
            let isDraining = draining.load(ordering: .sequentiallyConsistent)
            if !isDraining {
                if stopped.load(ordering: .sequentiallyConsistent) || condition() { return }
            }
            if let job = next() {
                unsafe job.runSynchronously(on: owner.asUnownedSerialExecutor())
                continue
            }
            if isDraining {
                if inbox.jobs.close() { closed.store(true, ordering: .sequentiallyConsistent) }
                continue
            }
            inbox.sleep(unless: { isHalted })
        }
    }

    private func next() -> UnownedJob? {
        queue.withLock { queue in
            var jobs = inbox.jobs.take()
            while let link = jobs.next() {
                queue.push(link.job)
            }
            return queue.pop()
        }
    }

    private var isHalted: Bool {
        draining.load(ordering: .sequentiallyConsistent) || stopped.load(ordering: .sequentiallyConsistent)
    }

    func stop() {
        stopped.store(true, ordering: .sequentiallyConsistent)
        inbox.wake()
    }

    func shutdown(as owner: some SerialExecutor) {
        draining.store(true, ordering: .sequentiallyConsistent)
        inbox.wake()
        drainIfIdle(as: owner)
    }

    private func drainIfIdle(as owner: some SerialExecutor) {
        guard draining.load(ordering: .sequentiallyConsistent),
            !closed.load(ordering: .sequentiallyConsistent)
        else { return }
        let entered = running.compareExchange(
            expected: false,
            desired: true,
            ordering: .sequentiallyConsistent
        ).exchanged
        guard entered else { return }
        loop(until: { false }, as: owner)
        running.store(false, ordering: .sequentiallyConsistent)
    }
}

extension Thread.Executor.Donated {

    var runtime: Executor.Runtime {
        if closed.load(ordering: .sequentiallyConsistent) { return .terminated }
        return draining.load(ordering: .sequentiallyConsistent) ? .draining : .running
    }

    func isIsolating(_ owner: some SerialExecutor) -> Bool {
        Thread.Executor.Current.slot.value === owner
    }
}
