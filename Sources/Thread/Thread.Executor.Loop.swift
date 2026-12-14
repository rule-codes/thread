import CPU
import Executor
import Stack_Atomic
extension Thread.Executor {

    final class Loop {

        let mode: Mode
        let followsOverride: Bool

        let inbox: Thread.Executor.Wait.Inbox
        let shutdown: CPU.Atomic.Flag
        let exited: CPU.Atomic.Flag

        var queue: Executor.Job.Priority

        unowned var executor: Thread.Executor?

        init(mode: Mode, followsOverride: Bool) {
            self.mode = mode
            self.followsOverride = followsOverride
            self.inbox = .init()
            self.shutdown = .init()
            self.exited = .init()
            self.queue = .init()
            self.executor = nil
        }
    }
}

extension Thread.Executor.Loop {

    func run() {
        while true {
            admit()
            if let job = queue.pop() {
                guard let executor else { return }
                executor.run(job)
                continue
            }
            guard shutdown.isSet else {
                inbox.sleep(unless: { shutdown.isSet })
                continue
            }
            guard inbox.jobs.close() else { continue }
            exited.set()
            return
        }
    }

    private func admit() {
        var jobs = inbox.jobs.take()
        while let link = jobs.next() {
            queue.push(link.job)
        }
    }

    func end() {
        shutdown.set()
        inbox.wake()
    }
}
