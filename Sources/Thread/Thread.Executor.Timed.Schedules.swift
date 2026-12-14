import Executor
import Stack_Atomic

extension Thread.Executor.Timed {

    struct Schedules: ~Copyable {
        var continuous: Executor.Job.Schedule<Clock.Continuous.Instant>
        var suspending: Executor.Job.Schedule<Clock.Suspending.Instant>
        let count: Count

        init(count: Count) {
            self.continuous = .init()
            self.suspending = .init()
            self.count = count
        }
    }
}

extension Thread.Executor.Timed.Schedules {

    var isEmpty: Bool { continuous.isEmpty && suspending.isEmpty }

    mutating func schedule(
        _ job: UnownedJob,
        at instant: Thread.Executor.Timed.Instant,
        tolerance: Swift.Duration
    ) {
        switch instant {
        case .continuous(let deadline):
            continuous.schedule(job, at: deadline, tolerance: tolerance)

        case .suspending(let deadline):
            suspending.schedule(job, at: deadline, tolerance: tolerance)
        }
    }

    mutating func admit(_ inbox: borrowing Thread.Executor.Timed.Inbox) {
        var chain = inbox.take()
        while let link = chain.next() {
            let node = link.take()
            schedule(node.job, at: node.instant, tolerance: node.tolerance)
        }
    }

    mutating func fire(_ body: (UnownedJob) -> Void) {
        var fired = 0
        if !continuous.isEmpty {
            continuous.drain(now: Clock.Continuous.now) { job in
                fired += 1
                body(job)
            }
        }
        if !suspending.isEmpty {
            suspending.drain(now: Clock.Suspending.now) { job in
                fired += 1
                body(job)
            }
        }
        count.record(jobs: fired)
    }

    mutating func flush(_ body: (UnownedJob) -> Void) {
        var fired = 0
        while let job = continuous.pop(now: Clock.Continuous.Instant(offset: .seconds(Int64.max))) {
            fired += 1
            body(job)
        }
        while let job = suspending.pop(now: Clock.Suspending.Instant(offset: .seconds(Int64.max))) {
            fired += 1
            body(job)
        }
        count.record(jobs: fired)
    }

    var continuousWake: Clock.Continuous.Instant? { continuous.wake }

    var suspendingWake: Clock.Continuous.Instant? {
        guard let wake = suspending.wake else { return nil }
        let left = max(wake.offset - Clock.Suspending.now.offset, .zero)
        return Clock.Continuous.Instant(offset: Clock.Continuous.now.offset + left)
    }

    var wake: Clock.Continuous.Deadline {
        switch (continuousWake, suspendingWake) {
        case (nil, nil): .never
        case (let one?, nil), (nil, let one?): .at(one)
        case (let one?, let other?): .at(min(one, other))
        }
    }
}
