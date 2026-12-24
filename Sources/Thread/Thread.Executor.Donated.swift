import CPU
import Executor
import Kernel_Thread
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
        // SAFETY: the queue outlives one run(until:); only the one thread that runs it takes the lock, never around a job, so it is not contended.
        private let queue: Mutex<Executor.Job.Priority>
        // SAFETY: the schedules outlive one run(until:) as the queue does; the thread that runs the executor takes the lock, and a timed enqueue on that thread, never around a job.
        private let schedules: Mutex<Thread.Executor.Timed.Schedules>
        let timed: Thread.Executor.Timed.Count

        convenience init(name: StaticString) {
            self.init(name: name, inbox: .init())
        }

        private init(name: StaticString, inbox: consuming Thread.Executor.Wait.Inbox) {
            self.name = name
            self.inbox = inbox
            self.draining = .init(false)
            self.closed = .init(false)
            self.stopped = .init(false)
            self.running = .init(false)
            self.queue = .init(.init())
            let timed = Thread.Executor.Timed.Count()
            self.timed = timed
            self.schedules = .init(.init(count: timed))
        }
    }
}

#if os(Windows)
    extension Thread.Executor.Donated {

        convenience init(name: StaticString, message: Thread.Executor.Wait.Message) {
            self.init(name: name, inbox: .init(message: message))
        }
    }
#endif

extension Thread.Executor.Donated {

    func push(_ job: UnownedJob) {
        if Thread.Executor.holding(self, { inbox.push(job) }) { return }
        preconditionFailure(
            "\(name).enqueue(_:) after shutdown() closed its inbox: the job cannot run on the executor's thread"
        )
    }

    func schedule(
        _ job: UnownedJob,
        at instant: Thread.Executor.Timed.Instant,
        tolerance: Swift.Duration,
        as owner: some SerialExecutor
    ) {
        if isIsolating(owner) {
            schedules.withLock { $0.schedule(job, at: instant, tolerance: tolerance) }
            return
        }
        let node = Thread.Executor.Timed.Node(job: job, instant: instant, tolerance: tolerance)
        if Thread.Executor.holding(self, { inbox.push(node) }) { return }
        preconditionFailure(
            "\(name).enqueue(_:at:tolerance:clock:) after shutdown() closed its inbox: the job cannot run on the executor's thread"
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
            if draining.load(ordering: .sequentiallyConsistent) { return drain(as: owner) }
            #if os(Windows)
                if let message = inbox.message, message.pump() {
                    stopped.store(true, ordering: .sequentiallyConsistent)
                }
            #endif
            if stopped.load(ordering: .sequentiallyConsistent) || condition() { return }
            if let job = next() {
                unsafe job.runSynchronously(on: owner.asUnownedSerialExecutor())
                continue
            }
            inbox.sleep(until: schedules.withLock { $0.wake }, unless: { isHalted })
        }
    }

    private func drain(as owner: some SerialExecutor) {
        let previous = Thread.Executor.Current.slot.value
        Thread.Executor.Current.slot.value = owner
        defer { Thread.Executor.Current.slot.value = previous }

        while !closed.load(ordering: .sequentiallyConsistent) {
            if let job = next() {
                unsafe job.runSynchronously(on: owner.asUnownedSerialExecutor())
                continue
            }
            if flush() { continue }
            if inbox.close() { closed.store(true, ordering: .sequentiallyConsistent) }
        }
    }

    private func next() -> UnownedJob? {
        queue.withLock { queue in
            var jobs = inbox.jobs.take()
            while let link = jobs.next() {
                queue.push(link.job)
            }
            schedules.withLock { schedules in
                schedules.admit(inbox.timed)
                schedules.fire { queue.push($0) }
            }
            return queue.pop()
        }
    }

    private func flush() -> Bool {
        queue.withLock { queue in
            schedules.withLock { schedules in
                schedules.admit(inbox.timed)
                guard !schedules.isEmpty else { return false }
                schedules.flush { queue.push($0) }
                return true
            }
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
        drain(as: owner)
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
