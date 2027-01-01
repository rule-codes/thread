#if os(Windows)

    import Kernel_Test_Support
    import Kernel_Thread
    import Microsoft_Windows_32_Message
    import Testing

    import Thread

    @Suite
    struct `Thread.Executor.Message Tests` {}

    private actor Resident {
        let executor: Thread.Executor.Message

        nonisolated var unownedExecutor: UnownedSerialExecutor {
            unsafe executor.asUnownedSerialExecutor()
        }

        var jobs: [Int] = []

        init(_ executor: Thread.Executor.Message) {
            self.executor = executor
        }

        func record(_ value: Int) { jobs.append(value) }

        func post(_ words: Range<Int>) throws(Microsoft.Windows32.Message.Error) {
            for word in words {
                try Microsoft.Windows32.Message.Queue.post(.application, word: UInt(word))
            }
        }

        func quit(code: Int32) {
            Microsoft.Windows32.Message.Queue.quit(code: code)
        }

        func quitting(code: Int32) -> Task<Void, Never> {
            Microsoft.Windows32.Message.Queue.quit(code: code)
            return Task { self.record(1) }
        }

        func stopping(_ executor: Thread.Executor.Message, leaving count: Int) -> [Task<Void, Never>] {
            let waiting = (0..<count).map { value in Task { self.record(value) } }
            executor.stop()
            return waiting
        }

        func name() throws(Microsoft.Windows32.Kernel.Thread.Error) -> Swift.String {
            try Microsoft.Windows32.Kernel.Thread.Description.get()
        }
    }

    private struct Posted {
        let words: AsyncStream<Int>
        let take: @Sendable (Microsoft.Windows32.Message) -> Bool

        init(taking: @escaping @Sendable (Int) -> Bool = { _ in true }) {
            let (words, continuation) = AsyncStream.makeStream(of: Int.self)
            self.words = words
            self.take = { message in
                guard message.kind == .application, taking(Int(message.word)) else { return false }
                continuation.yield(Int(message.word))
                return true
            }
        }

        func first(_ count: Int) async -> [Int] {
            var seen: [Int] = []
            for await word in words {
                seen.append(word)
                if seen.count == count { break }
            }
            return seen
        }
    }

    extension `Thread.Executor.Message Tests` {
        @Test
        func `jobs and posted messages both arrive, each in its own order`() async throws {
            let posted = Posted()
            let executor = Thread.Executor.Message(thread: .init(), takes: posted.take)
            let resident = Resident(executor)

            try await resident.post(0..<100)
            for value in 0..<100 {
                await resident.record(value)
            }

            #expect(await posted.first(100) == Array(0..<100))
            #expect(await resident.jobs == Array(0..<100))
            executor.shutdown()
            #expect(executor.runtime == .terminated)
        }

        @Test
        func `a flood of messages does not starve jobs`() async throws {
            let executor = Thread.Executor.Message(thread: .init()) { message in
                guard message.kind == .application else { return false }
                if message.word < 1_000_000 {
                    do {
                        try Microsoft.Windows32.Message.Queue.post(.application, word: message.word + 1)
                    } catch {
                    }
                }
                return true
            }
            let resident = Resident(executor)
            try await resident.post(0..<1)

            await resident.record(1)

            #expect(await resident.jobs == [1])
            executor.shutdown()
        }

        @Test
        func `a flood of jobs does not starve messages`() async throws {
            let posted = Posted()
            let executor = Thread.Executor.Message(thread: .init(), takes: posted.take)
            let resident = Resident(executor)
            let flood = Task {
                var value = 0
                while !Task.isCancelled {
                    await resident.record(value)
                    value += 1
                }
            }

            try await resident.post(0..<200)

            #expect(await posted.first(200) == Array(0..<200))
            flood.cancel()
            await flood.value
            executor.shutdown()
        }

        @Test
        func `the hook takes the message it answers true for and leaves the rest`() async throws {
            let posted = Posted(taking: { $0 == 1 })
            let executor = Thread.Executor.Message(thread: .init(), takes: posted.take)

            try await Resident(executor).post(0..<3)

            #expect(await posted.first(1) == [1])
            executor.shutdown()
        }

        @Test
        func `two executors run at once on their own threads`() async throws {
            let first = Thread.Executor.Message(thread: .init(name: "first"))
            let second = Thread.Executor.Message(thread: .init(name: "second"))

            async let one = Resident(first).name()
            async let other = Resident(second).name()

            #expect(try await one == "first")
            #expect(try await other == "second")
            first.shutdown()
            second.shutdown()
        }

        @Test
        func `an unnamed thread is named for an executor and takes the stack asked for`() async throws {
            let executor = Thread.Executor.Message(thread: .init(stack: .init(size: 1_048_576)))

            #expect(try await Resident(executor).name() == "executor")
            executor.shutdown()
        }

        @Test
        func `run on the caller's thread ends at stop and runs jobs again`() async throws {
            let executor = Thread.Executor.Message()
            let resident = Resident(executor)

            let first = try Thread.Executor.Test.spawn { _ = try executor.run() }
            await resident.record(1)
            executor.stop()
            try first.join()

            let second = try Thread.Executor.Test.spawn { _ = try executor.run() }
            await resident.record(2)
            executor.stop()
            try second.join()

            #expect(executor.exit == nil)
            executor.shutdown()
            #expect(executor.runtime == .terminated)
        }

        @Test
        func `an executor with a thread of its own refuses a run on another`() {
            let executor = Thread.Executor.Message(thread: .init())
            #expect(throws: Thread.Executor.Error.running) { _ = try executor.run() }
            executor.shutdown()
        }

        @Test
        func `a quit message ends the caller's run with its code`() async throws {
            let executor = Thread.Executor.Message()
            let running = try Thread.Executor.Test.spawn { _ = try executor.run() }

            await Resident(executor).quit(code: 7)
            try running.join()

            #expect(executor.exit == 7)
            executor.shutdown()
        }

        @Test
        func `a quit message ends a thread the executor started, after the jobs that wait`() async {
            let executor = Thread.Executor.Message(thread: .init())
            let resident = Resident(executor)

            let waiting = await resident.quitting(code: -3)
            await waiting.value

            #expect(executor.exit == -3)
            executor.shutdown()
            #expect(executor.runtime == .terminated)
        }

        @Test
        func `stopping runs the jobs that wait`() async {
            let executor = Thread.Executor.Message(thread: .init())
            let resident = Resident(executor)

            let waiting = await resident.stopping(executor, leaving: 100)
            for task in waiting { await task.value }
            executor.shutdown()

            #expect(executor.runtime == .terminated)
        }

        @Test
        func `idle work runs while it says it has more, and jobs still arrive`() async {
            let (done, continuation) = AsyncStream.makeStream(of: Void.self)
            let ran = Kernel.Thread.Test.Box(0)
            let executor = Thread.Executor.Message(
                thread: .init(),
                idle: {
                    let count = ran.withLock {
                        $0 += 1
                        return $0
                    }
                    if count == 1_000 { continuation.yield() }
                    return count < 1_000
                }
            )

            await Resident(executor).record(1)
            for await _ in done { break }

            #expect(ran.withLock { $0 } >= 1_000)
            executor.shutdown()
        }

        @Test(.bug("https://github.com/rule-codes/Issues/issues/428"))
        func `a job with a deadline runs no earlier than it`() async {
            let executor = Thread.Executor.Message(thread: .init())

            let ran = await Thread.Executor.Test.Timed.run(on: executor, measuring: ContinuousClock()) { job, delay, tolerance in
                executor.enqueue(ExecutorJob(job), after: delay, tolerance: tolerance, clock: ContinuousClock())
            }

            #expect(Thread.Executor.Test.Timed.onTime(ran), "\(ran)")
            #expect(executor.timed.jobs == 2)
            executor.shutdown()
        }
    }

#endif
