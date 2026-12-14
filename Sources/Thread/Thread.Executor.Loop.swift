import CPU
import Executor
import Stack_Atomic
extension Thread.Executor {

    final class Loop {

        let mode: Mode
        let priorityTracking: Bool

        let inbox: Thread.Executor.Wait.Inbox
        let shutdown: CPU.Atomic.Flag
        let exited: CPU.Atomic.Flag

        unowned var executor: Thread.Executor?

        init(mode: Mode, priorityTracking: Bool) {
            self.mode = mode
            self.priorityTracking = priorityTracking
            self.inbox = .init()
            self.shutdown = .init()
            self.exited = .init()
            self.executor = nil
        }
    }
}

extension Thread.Executor.Loop {

    func run() {
        while true {
            var jobs = inbox.jobs.take()
            if jobs.isEmpty {
                guard shutdown.isSet else {
                    inbox.sleep(unless: { shutdown.isSet })
                    continue
                }
                guard inbox.jobs.close() else { continue }
                exited.set()
                return
            }
            while let link = jobs.next() {
                guard let executor else { return }
                executor.run(link.job)
            }
        }
    }

    func end() {
        shutdown.set()
        inbox.wake()
    }
}
