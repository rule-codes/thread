import CPU
import Executor
import Kernel_Completion
import Kernel_Thread
import Stack_Atomic
import Synchronization

extension Thread.Executor.Completion.Loop {

    final class Owner {
        let loop: Thread.Executor.Completion.Loop

        private unowned let executor: Thread.Executor.Completion
        private let maxCompletionsPerPoll: Cardinal
        private let tick: (((Span<Kernel.Completion.Event>) -> Void) throws(Kernel.Completion.Error) -> Void) -> Thread.Executor.Completion.Outcome
        var ready: Thread.Executor.Ready

        init(
            loop: Thread.Executor.Completion.Loop,
            executor: Thread.Executor.Completion,
            maxCompletionsPerPoll: Cardinal,
            tick: @escaping (((Span<Kernel.Completion.Event>) -> Void) throws(Kernel.Completion.Error) -> Void) -> Thread.Executor.Completion.Outcome
        ) {
            self.loop = loop
            self.executor = executor
            self.maxCompletionsPerPoll = maxCompletionsPerPoll
            self.tick = tick
            self.ready = .init(count: loop.count)
        }
    }
}

extension Thread.Executor.Completion.Loop.Owner {

    static let slot: Kernel.Thread.Local<Thread.Executor.Completion.Loop.Owner> = Thread.Executor.Current.local()

    func run() {
        Thread.Executor.Current.slot.value = loop
        Self.slot.value = self
        defer {
            Self.slot.value = nil
            Thread.Executor.Current.slot.value = nil
        }
        var events: [Kernel.Completion.Event] = []
        events.reserveCapacity(Int(clamping: min(maxCompletionsPerPoll, Thread.Executor.Ready.most)))

        while !loop.shutdown.isSet {
            runJobs()
            if loop.shutdown.isSet { break }

            events.removeAll(keepingCapacity: true)
            let failure: Kernel.Completion.Error?
            do throws(Kernel.Completion.Error) {
                try wait(into: &events)
                failure = nil
            } catch {
                failure = error
            }
            if loop.shutdown.isSet { break }

            let outcome = tick { (body: (Span<Kernel.Completion.Event>) -> Void) throws(Kernel.Completion.Error) in
                if let failure { throw failure }
                body(events.span)
            }
            if case .halt = outcome { loop.shutdown.set() }
        }

        repeat {
            ready.flush()
            runJobs()
        } while !ready.schedules.isEmpty || !loop.timed.close() || !loop.inbox.close()
        loop.exited.set()
    }

    private func wait(into events: inout [Kernel.Completion.Event]) throws(Kernel.Completion.Error) {
        let deadline = loop.inbox.park() && loop.timed.park() ? ready.schedules.wake : nil
        func collect(_ event: Kernel.Completion.Event) {
            events.append(event)
        }
        try loop.source.withLock { source throws(Kernel.Completion.Error) in
            if let deadline {
                _ = try source.kernel.wait(until: deadline, collect)
            } else {
                _ = try source.kernel.flush()
                source.kernel.drain(collect)
            }
        }
    }

    private func runJobs() {
        while let job = ready.next(loop.inbox, loop.timed) {
            unsafe Thread.Executor.runJob(job, onSerial: executor.asUnownedSerialExecutor(), followsOverride: false)
        }
    }
}
