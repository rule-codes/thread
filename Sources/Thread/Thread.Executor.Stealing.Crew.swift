import CPU
import Executor
import Kernel_Thread
import Stack_Atomic
import Synchronization

extension Thread.Executor.Stealing {

    @safe
    final class Crew {
        let workers: [Worker]
        let inbox: Executor.Job.Inbox
        let timed: Thread.Executor.Timed.Inbox
        let tally: Thread.Executor.Timed.Count
        let local: Kernel.Thread.Local<Worker>
        let shutdown: CPU.Atomic.Flag
        let count: Kernel.Thread.Count
        let followsOverride: Bool

        private let sleepers: CPU.Cache.Padded<Atomic<Int>>
        // swift-linter:disable:next lock without reason
        // REASON: a worker with no job must block; the lock guards only asleep and permits on the way to sleep and on a wake, and an enqueue takes it only when sleepers says a worker sleeps.
        private let idle: Thread.Executor.Wait.Condvar
        private var asleep: Int
        private var permits: Int

        var executor: UnownedTaskExecutor?

        init(workers: [Worker], count: Kernel.Thread.Count, timed: Thread.Executor.Timed.Count, followsOverride: Bool) {
            self.workers = workers
            self.inbox = Executor.Job.Inbox()
            self.timed = .init()
            self.tally = timed
            do throws(Kernel.Thread.Error) {
                self.local = try Kernel.Thread.Local<Worker>()
            } catch {
                preconditionFailure("Thread.Executor.Stealing: no thread-local slot for its workers: \(error)")
            }
            self.shutdown = .init()
            self.count = count
            self.followsOverride = followsOverride
            self.sleepers = .init(Atomic<Int>(0))
            self.idle = .init()
            self.asleep = 0
            self.permits = 0
            unsafe self.executor = nil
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
        guard let executor = unsafe executor else {
            preconditionFailure("Thread.Executor.Stealing: a job reached a crew that no pool runs")
        }
        unsafe Thread.Executor.runJob(job, onTask: executor, followsOverride: followsOverride)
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

    func sleep(until wake: @autoclosure () -> Clock.Continuous.Deadline, unless found: () -> Bool) -> Bool {
        idle.withLock { asleep += 1 }
        sleepers.value.add(1, ordering: .sequentiallyConsistent)
        atomicMemoryFence(ordering: .sequentiallyConsistent)
        defer { sleepers.value.subtract(1, ordering: .sequentiallyConsistent) }
        if shutdown.isSet || found() {
            idle.withLock {
                asleep -= 1
                permits = min(permits, asleep)
            }
            return false
        }
        let deadline = wake()
        idle.withLock {
            while permits == 0 && !shutdown.isSet {
                guard idle.wait(until: deadline) else { break }
            }
            if permits > 0 { permits -= 1 }
            asleep -= 1
        }
        return true
    }
}
