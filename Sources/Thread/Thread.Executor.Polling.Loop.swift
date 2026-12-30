#if !os(Windows)

    import CPU
    import Executor
    package import Kernel_Event
    import Kernel_Thread
    import Stack_Atomic
    package import Synchronization
    import Synchronizer

    extension Thread.Executor.Polling {

        package final class Loop: Sendable {

            let inbox: Executor.Job.Inbox
            let timed: Thread.Executor.Timed.Inbox
            // SAFETY: a lock, not an actor: the loop polls on its own thread and cannot await; that thread's jobs register between two polls, so the lock is never waited for.
            package let source: Mutex<Thread.Executor.Wait.Event.Source>
            let wakeup: Kernel.Wakeup.Channel
            let shutdown: CPU.Atomic.Flag
            let exited: CPU.Atomic.Flag
            // SAFETY: a loop at rest has no source to block on; the lock guards only its way to sleep and a wake, and an enqueue takes it only when its push found the loop parked.
            let idle: Synchronizer.Blocking<1>
            let count: Thread.Executor.Timed.Count
            let followsOverride: Bool

            init(source: consuming sending Kernel.Event.Source, followsOverride: Bool) {
                self.inbox = Executor.Job.Inbox()
                self.timed = .init()
                self.wakeup = source.wakeup
                self.source = Mutex(.init(source: consume source))
                self.shutdown = .init()
                self.exited = .init()
                self.idle = .init()
                self.count = .init()
                self.followsOverride = followsOverride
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
            if let owner = Owner.slot.value, owner.loop === self {
                owner.ready.schedules.schedule(job, at: instant, tolerance: tolerance)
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
                try source.withLock { source throws(Kernel.Event.Driver.Error) in
                    try source.source.deregister(id: id, lent: descriptor)
                }
            } catch {
            }
        }

        func end() {
            shutdown.set()
            wake()
        }

        func wake() {
            wakeup.wake()
            idle.synchronize {}
            idle.broadcast(condition: 0)
        }
    }

#endif
