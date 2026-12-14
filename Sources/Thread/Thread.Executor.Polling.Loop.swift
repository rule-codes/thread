import CPU
import Executor
import Stack_Atomic
#if !os(Windows)

    extension Thread.Executor.Polling {

        @safe
        final class Loop {

            let inbox: Executor.Job.Inbox
            var waitSource: Thread.Executor.Wait.Event.Source
            let shutdown: CPU.Atomic.Flag
            let exited: CPU.Atomic.Flag

            var queue: Executor.Job.Priority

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
                self.queue = .init()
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
                waitSource.wakeup.wake()
                return true

            case .closed:
                return false
            }
        }

        func end() {
            shutdown.set()
            waitSource.wakeup.wake()
        }

        func run() {
            Thread.Executor.Current.slot.value = self
            defer { Thread.Executor.Current.slot.value = nil }
            var eventBuffer = [Kernel.Event](repeating: Kernel.Event.empty, count: maxEventsPerPoll)
            while !shutdown.isSet {
                runJobs()
                if shutdown.isSet { break }

                let deadline: Clock.Continuous.Deadline? = inbox.park() ? nil : .at(Clock.Continuous.now)
                let count: Cardinal
                let waitError: Kernel.Event.Driver.Error?
                do throws(Kernel.Event.Driver.Error) {
                    count = try waitSource.wait(deadline: deadline, into: &eventBuffer)
                    waitError = nil
                } catch {
                    count = .zero
                    waitError = error
                }
                if shutdown.isSet { break }

                let outcome = tick { (body: (Span<Kernel.Event>) -> Void) throws(Kernel.Event.Driver.Error) in
                    if let waitError { throw waitError }
                    body(eventBuffer.span.extracting(first: Int(clamping: count)))
                }
                if case .halt = outcome {
                    shutdown.set()
                    break
                }
            }

            repeat {
                runJobs()
            } while !inbox.close()
            exited.set()
        }

        private func runJobs() {
            while true {
                var jobs = inbox.take()
                while let link = jobs.next() {
                    queue.push(link.job)
                }
                guard let job = queue.pop() else { return }
                guard let executor else { return }
                executor.run(job)
            }
        }
    }

#endif
