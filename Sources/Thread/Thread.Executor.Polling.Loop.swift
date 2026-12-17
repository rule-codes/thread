import CPU
import Executor
package import Kernel_Event
import Kernel_Thread
import Stack_Atomic
#if !os(Windows)

    extension Thread.Executor.Polling {

        @safe
        package final class Loop {

            let inbox: Executor.Job.Inbox
            var waitSource: Thread.Executor.Wait.Event.Source
            let shutdown: CPU.Atomic.Flag
            let exited: CPU.Atomic.Flag
            // swift-linter:disable:next lock without reason
            // REASON: a loop at rest has no source to block on; the lock guards only its way to sleep and a wake, and an enqueue takes it only when its push found the loop parked.
            let idle: Thread.Executor.Wait.Condvar

            var queue: Executor.Job.Priority
            let timed: Thread.Executor.Timed.Inbox
            var schedules: Thread.Executor.Timed.Schedules
            let count: Thread.Executor.Timed.Count

            let maxEventsPerPoll: Int
            let followsOverride: Bool
            private let tick: (((Span<Kernel.Event>) -> Void) throws(Kernel.Event.Driver.Error) -> Void) -> Outcome

            unowned var executor: Thread.Executor.Polling?

            init(
                source: consuming Kernel.Event.Source,
                maxEventsPerPoll: Int,
                followsOverride: Bool,
                tick: @escaping (((Span<Kernel.Event>) -> Void) throws(Kernel.Event.Driver.Error) -> Void) -> Outcome
            ) {
                self.inbox = Executor.Job.Inbox()
                self.waitSource = .init(source: consume source)
                self.shutdown = .init()
                self.exited = .init()
                self.idle = .init()
                self.queue = .init()
                self.timed = .init()
                let count = Thread.Executor.Timed.Count()
                self.count = count
                self.schedules = .init(count: count)
                self.maxEventsPerPoll = maxEventsPerPoll
                self.followsOverride = followsOverride
                self.tick = tick
                self.executor = nil
            }
        }
    }

    extension Thread.Executor.Polling.Loop {

        func push(_ job: UnownedJob) -> Bool {
            switch inbox.push(Executor.Job.Link(job)) {
            case .added:
                return true

            case .wake:
                wake()
                return true

            case .closed:
                return false
            }
        }

        func schedule(_ job: UnownedJob, at instant: Thread.Executor.Timed.Instant, tolerance: Swift.Duration) -> Bool {
            if Thread.Executor.Current.slot.value === self {
                schedules.schedule(job, at: instant, tolerance: tolerance)
                return true
            }
            let link = Thread.Executor.Timed.Link(
                Thread.Executor.Timed.Node(job: job, instant: instant, tolerance: tolerance)
            )
            switch timed.push(link) {
            case .added:
                return true

            case .wake:
                wake()
                return true

            case .closed:
                return push(link.take().job)
            }
        }

        package func deregister(_ id: Kernel.Event.ID, lent descriptor: borrowing Kernel.Descriptor) {
            do throws(Kernel.Event.Driver.Error) {
                try waitSource.source.deregister(id: id, lent: descriptor)
            } catch {
            }
        }

        func end() {
            shutdown.set()
            wake()
        }

        func wake() {
            waitSource.wakeup.wake()
            idle.withLock {}
            idle.wake.all()
        }

        func run() {
            Thread.Executor.Current.slot.value = self
            defer { Thread.Executor.Current.slot.value = nil }
            var eventBuffer = [Kernel.Event](repeating: Kernel.Event.empty, count: maxEventsPerPoll)
            var alarm = Thread.Executor.Polling.Alarm(source: waitSource.source)
            defer { alarm.remove(from: waitSource.source) }
            while !shutdown.isSet {
                runJobs()
                if shutdown.isSet { break }

                let deadline: Clock.Continuous.Deadline? =
                    if inbox.park() && timed.park() {
                        alarm.deadline(for: schedules, on: waitSource.source)
                    } else {
                        .at(Clock.Continuous.now)
                    }
                var count: Cardinal
                let waitError: Kernel.Event.Driver.Error?
                do throws(Kernel.Event.Driver.Error) {
                    count = try waitSource.wait(deadline: deadline, into: &eventBuffer)
                    waitError = nil
                } catch {
                    count = .zero
                    waitError = error
                }
                if shutdown.isSet { break }
                count = alarm.remove(from: &eventBuffer, count: count)

                let outcome = tick { (body: (Span<Kernel.Event>) -> Void) throws(Kernel.Event.Driver.Error) in
                    if let waitError { throw waitError }
                    body(eventBuffer.span.extracting(first: Int(clamping: count)))
                }
                switch outcome {
                case .continue:
                    continue

                case .rest:
                    rest()

                case .halt:
                    shutdown.set()
                }
            }

            repeat {
                runJobs()
                schedules.admit(timed)
                schedules.flush { queue.push($0) }
                runJobs()
            } while !(timed.close() && inbox.close())
            exited.set()
        }

        private func rest() {
            while !shutdown.isSet {
                runJobs()
                let deadline = schedules.wake
                idle.withLock {
                    while !shutdown.isSet && inbox.park() && timed.park() {
                        guard idle.wait(until: deadline) else { return }
                    }
                }
            }
        }

        private func runJobs() {
            while true {
                var jobs = inbox.take()
                while let link = jobs.next() {
                    queue.push(link.job)
                }
                schedules.admit(timed)
                schedules.fire { queue.push($0) }
                guard let job = queue.pop() else { return }
                guard let executor else { return }
                executor.run(job)
            }
        }
    }

#endif
