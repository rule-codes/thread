import CPU
import Executor
import Stack_Atomic
import Synchronization

extension Thread.Executor.Stealing {

    final class Crew {
        let workers: [Worker]
        let inbox: Executor.Job.Inbox
        let local: Kernel.Thread.Local<Worker>
        let shutdown: CPU.Atomic.Flag
        let count: Kernel.Thread.Count
        let priorityTracking: Bool

        private let sleepers: CPU.Cache.Padded<Atomic<Int>>
        // swift-linter:disable:next lock without reason
        // REASON: a worker with no job must block; the lock guards only asleep and permits on the way to sleep and on a wake, and an enqueue takes it only when sleepers says a worker sleeps.
        private let idle: Thread.Executor.Wait.Condvar
        private var asleep: Int
        private var permits: Int

        unowned var pool: Thread.Executor.Stealing?

        init(workers: [Worker], count: Kernel.Thread.Count, priorityTracking: Bool) {
            self.workers = workers
            self.inbox = Executor.Job.Inbox()
            do throws(Kernel.Thread.Error) {
                self.local = try Kernel.Thread.Local<Worker>()
            } catch {
                preconditionFailure("Thread.Executor.Stealing: no thread-local slot for its workers: \(error)")
            }
            self.shutdown = .init()
            self.count = count
            self.priorityTracking = priorityTracking
            self.sleepers = .init(Atomic<Int>(0))
            self.idle = .init()
            self.asleep = 0
            self.permits = 0
            self.pool = nil
        }
    }
}

extension Thread.Executor.Stealing.Crew {
    func end() {
        shutdown.set()
        idle.withLock {}
        idle.wake.all()
    }

    func run(_ job: UnownedJob) {
        pool?.run(job)
    }
}

extension Thread.Executor.Stealing.Crew {

    func notify() {
        atomicMemoryFence(ordering: .sequentiallyConsistent)
        guard sleepers.value.load(ordering: .sequentiallyConsistent) > 0 else { return }
        let signal: Bool = idle.withLock {
            guard permits < asleep else { return false }
            permits += 1
            return true
        }
        if signal { idle.wake() }
    }

    func sleep(unless found: () -> Bool) -> Bool {
        sleepers.value.add(1, ordering: .sequentiallyConsistent)
        atomicMemoryFence(ordering: .sequentiallyConsistent)
        defer { sleepers.value.subtract(1, ordering: .sequentiallyConsistent) }
        if shutdown.isSet || found() { return false }
        idle.withLock {
            asleep += 1
            while permits == 0 && !shutdown.isSet {
                idle.wait()
            }
            if permits > 0 { permits -= 1 }
            asleep -= 1
        }
        return true
    }
}
