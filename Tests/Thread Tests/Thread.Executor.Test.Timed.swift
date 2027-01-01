import Synchronization

@testable import Thread

extension Thread.Executor.Test {

    final class Hand: TaskExecutor, Sendable {
        let send: @Sendable (UnownedJob) -> Void
        let then: (any _Concurrency.Executor)?
        let started: Atomic<Bool>

        init(then: (any _Concurrency.Executor)? = nil, _ send: @escaping @Sendable (UnownedJob) -> Void) {
            self.send = send
            self.then = then
            self.started = .init(false)
        }

        func enqueue(_ job: consuming ExecutorJob) {
            guard started.exchange(true, ordering: .acquiringAndReleasing), let then else {
                send(UnownedJob(job))
                return
            }
            then.enqueue(job)
        }
    }

    enum Timed {
        static let delays: [Duration] = [.milliseconds(100), .milliseconds(130)]
        static let tolerance: Duration = .seconds(1)

        static func run<Source: _Concurrency.Clock<Duration> & Sendable>(
            on target: any _Concurrency.Executor,
            measuring clock: Source,
            _ schedule: @escaping @Sendable (UnownedJob, Duration, Duration) -> Void
        ) async -> [Duration] {
            let start = clock.now
            // SAFETY: a Mutex, not an actor: it guards only short appends and reads of this record, none across an await; no atomic holds a collection.
            let ran = Mutex<[Duration]>(Array(repeating: .zero, count: delays.count))
            let jobs = delays.enumerated().map { index, delay in
                Task(executorPreference: Hand(then: target) { job in schedule(job, delay, tolerance) }) {
                    let elapsed = start.duration(to: clock.now)
                    ran.withLock { $0[index] = elapsed }
                }
            }
            for job in jobs { await job.value }
            return ran.withLock { $0 }
        }

        static func onTime(_ ran: [Duration]) -> Bool {
            zip(ran, delays).allSatisfy { ran, delay in ran >= delay }
        }
    }
}
