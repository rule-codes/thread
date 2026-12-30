import Executor
import Stack_Atomic

extension Thread.Executor {

    struct Ready: ~Copyable {
        private var queue: Executor.Job.Priority
        var schedules: Timed.Schedules

        init(count: Timed.Count) {
            self.queue = .init()
            self.schedules = .init(count: count)
        }
    }
}

extension Thread.Executor.Ready {

    static let most: Cardinal = 65_536

    mutating func next(
        _ inbox: borrowing Executor.Job.Inbox,
        _ timed: borrowing Thread.Executor.Timed.Inbox
    ) -> UnownedJob? {
        var jobs = inbox.take()
        while let link = jobs.next() {
            queue.push(link.job)
        }
        schedules.admit(timed)
        schedules.fire { queue.push($0) }
        return queue.pop()
    }

    mutating func flush() {
        schedules.flush { queue.push($0) }
    }
}
