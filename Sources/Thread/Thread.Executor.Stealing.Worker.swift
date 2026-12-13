import CPU
import Deque
import Deque_Stealing
import Executor
import Index
import Ordinal
import Queue
import Stack_Atomic

extension Thread.Executor.Stealing {

    // swift-linter:disable:next unchecked sendable without reason
    // REASON: deque, the owner's handle, and rngState are used only on the worker's own thread; thief is lock-free and Sendable; handle is written by start(crew:) and taken once at the end; exited is atomic.
    package final class Worker: @unchecked Sendable {
        let id: Index<Kernel.Thread>
        let deque: Queue::Queue<UnownedJob>.DoubleEnded.Stealing
        let thief: Queue::Queue<UnownedJob>.DoubleEnded.Stealing.Thief
        let exited: CPU.Atomic.Flag

        private var handle: Kernel.Thread.Handle?
        private var rngState: UInt32

        init(id: Index<Kernel.Thread>) {
            self.id = id
            let deque = Queue::Queue<UnownedJob>.DoubleEnded.Stealing(capacity: Index<UnownedJob>.Count(1024))
            self.thief = deque.thief
            self.deque = deque
            self.exited = .init()

            self.rngState = UInt32(truncatingIfNeeded: id.ordinal.rawValue) &+ 0x9E37_79B9
            if self.rngState == 0 { self.rngState = 1 }
        }
    }
}

extension Thread.Executor.Stealing.Worker {

    private func nextRandom() -> UInt32 {
        rngState ^= rngState &<< 13
        rngState ^= rngState &>> 17
        rngState ^= rngState &<< 5
        return rngState
    }
}

extension Thread.Executor.Stealing.Worker {
    func start(crew: Thread.Executor.Stealing.Crew) {
        let id = self.id
        self.handle = unsafe Kernel.Thread.trap(
            Ownership.Retained<Thread.Executor.Stealing.Crew>(crew)
        ) { retained in
            let crew = retained.consume()
            crew.workers[id].runLoop(crew: crew)
        }
    }

    func join() throws(Kernel.Thread.Error) {
        try handle.take()?.join()
    }

    func detach() {
        #if os(Windows)
            handle.take()?.detach()
        #else
            do throws(Kernel.Thread.Error) {
                try handle.take()?.detach()
            } catch {
            }
        #endif
    }
}

extension Thread.Executor.Stealing.Worker {

    private func admit(crew: Thread.Executor.Stealing.Crew) -> Bool {
        var jobs = crew.inbox.take()
        if jobs.isEmpty { return false }
        while let link = jobs.next() {
            if deque.push(link.job) != nil, crew.inbox.push(link) == .closed {
                crew.run(link.job)
            }
        }
        return true
    }

    private func steal(crew: Thread.Executor.Stealing.Crew) -> UnownedJob? {
        let count = crew.count
        guard count > .one else { return nil }
        var contended = true
        while contended {
            contended = false
            var victim = Index<Kernel.Thread>(Ordinal(UInt(nextRandom()))) % count
            var visited = Index<Kernel.Thread>.zero
            while visited < count {
                if victim != id {
                    switch crew.workers[victim].thief.steal() {
                    case .stolen(let job):
                        return job

                    case .lost:
                        contended = true

                    case .empty:
                        break
                    }
                }
                victim = (victim + .one) % count
                visited += .one
            }
        }
        return nil
    }

    private func next(crew: Thread.Executor.Stealing.Crew) -> UnownedJob? {
        if let job = deque.take() { return job }
        if admit(crew: crew), let job = deque.take() {
            if !deque.isEmpty { crew.notify() }
            return job
        }
        if let job = steal(crew: crew) {
            crew.notify()
            return job
        }
        return nil
    }

    fileprivate func runLoop(crew: Thread.Executor.Stealing.Crew) {
        crew.local.value = self
        defer {
            crew.local.value = nil
            exited.set()
        }

        while !crew.shutdown.isSet {
            if let job = next(crew: crew) {
                crew.run(job)
                continue
            }
            var found: UnownedJob? = nil
            if !crew.sleep(unless: {
                found = next(crew: crew)
                return found != nil
            }) {
                if let job = found { crew.run(job) }
            }
        }

        while true {
            if let job = next(crew: crew) {
                crew.run(job)
                continue
            }
            if crew.inbox.close() { return }
        }
    }
}
