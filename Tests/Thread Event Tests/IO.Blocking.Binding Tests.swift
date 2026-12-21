#if Event && Completion
    import Buffer
    import Thread_Event
    import Thread_Completion
    import Kernel
    import Kernel_Thread
    import Memory
    import Span
    import Synchronization
    import Testing
    import Thread

    extension Basic {
        fileprivate enum BindingTest {
            @Suite struct `Mandatory Binding` {}
            @Suite struct `Shared Executor` {}
            @Suite struct `Zero Hop` {}
            @Suite struct `Head Of Line` {}
        }
    }

    extension Basic.BindingTest.`Mandatory Binding` {
        @Test(.timeLimit(.minutes(1)))
        func `read survives Task.sleep — actor isolation pins to executor`() async throws {

            let io = IO.blocking()
            let pipe = try Kernel.Pipe.pipe()

            let ptr = UnsafeMutableRawBufferPointer.allocate(byteCount: 1, alignment: 1)
            defer { unsafe ptr.deallocate() }
            let writeBuf = unsafe Span<Byte>(_unsafeBytes: UnsafeRawBufferPointer(ptr))
            var readBuf = unsafe Span<Byte>.Output(buffer: ptr.assumingMemoryBound(to: Byte.self), initializedCount: 0)

            unsafe ptr[0] = 1
            _ = try await io.write(to: pipe.write, from: writeBuf)
            _ = try await io.read(from: pipe.read, into: &readBuf)

            try await Task.sleep(for: .milliseconds(10))

            unsafe ptr[0] = 2
            _ = try await io.write(to: pipe.write, from: writeBuf)
            readBuf.removeAll()
            let n = try await io.read(from: pipe.read, into: &readBuf)
            #expect(n == 1)
            #expect(unsafe ptr[0] == 2)
        }

        @Test(.timeLimit(.minutes(1)))
        func `many concurrent IOs with Task.sleep all progress`() async throws {
            let count = 16
            try await withThrowingTaskGroup(of: Void.self) { group in
                for _ in 0..<count {
                    group.addTask {
                        let io = IO.blocking()
                        let pipe = try Kernel.Pipe.pipe()

                        let ptr = UnsafeMutableRawBufferPointer.allocate(
                            byteCount: 1,
                            alignment: 1
                        )
                        defer { unsafe ptr.deallocate() }
                        unsafe ptr[0] = 7
                        let writeBuf = unsafe Span<Byte>(_unsafeBytes: UnsafeRawBufferPointer(ptr))
                        var readBuf = unsafe Span<Byte>.Output(buffer: ptr.assumingMemoryBound(to: Byte.self), initializedCount: 0)

                        _ = try await io.write(to: pipe.write, from: writeBuf)
                        try await Task.sleep(for: .milliseconds(1))
                        _ = try await io.read(from: pipe.read, into: &readBuf)
                    }
                }
                try await group.waitForAll()
            }
        }
    }

    private final class ThreadRecorder: Sendable {
        // SAFETY: a Mutex, not an actor: it guards only short appends and reads of this record, none across an await; no atomic holds a collection.
        private let storage = Mutex<[Kernel.Thread.ID]>([])
    }

    extension ThreadRecorder {
        func record(_ id: Kernel.Thread.ID) { storage.withLock { $0.append(id) } }
        func snapshot() -> [Kernel.Thread.ID] { storage.withLock { $0 } }
    }

    private final class OrderCounter: Sendable {
        // SAFETY: a Mutex, not an actor: it guards only short appends and reads of this record, none across an await; no atomic holds a collection.
        private let storage = Mutex<[Int]>([])
    }

    extension OrderCounter {
        func append(_ value: Int) { storage.withLock { $0.append(value) } }
        func snapshot() -> [Int] { storage.withLock { $0 } }
    }

    private func makeProbedIO(
        on executor: Thread.Executor,
        recorder: ThreadRecorder
    ) -> IO<Basic.Capabilities> {
        let actor = Thread.Actor(executor: executor)
        let capabilities = Basic.Capabilities(
            read: { fd, buf throws(Basic.Error) -> Cardinal in
                let id = await actor.id
                recorder.record(id)
                return try await actor.read(from: fd, into: &buf)
            },
            write: { fd, buf throws(Basic.Error) -> Cardinal in
                let id = await actor.id
                recorder.record(id)
                return try await actor.write(to: fd, from: buf)
            },
            close: { fd in
                await actor.close(consume fd)
            },
            ready: { _, _ throws(Basic.Error) in

            }
        )
        let runner = IO<Basic.Capabilities>.Runner(
            actor: actor,
            shutdown: {}
        )
        return IO(capabilities: capabilities, runner: runner)
    }

    extension Basic.BindingTest.`Shared Executor` {
        @Test(.timeLimit(.minutes(1)))
        func `two IOs on the same executor — both ops land on the SAME OS thread`() async throws {
            let executor = Thread.Executor()
            defer { executor.shutdown() }

            let recorder = ThreadRecorder()
            let ioA = makeProbedIO(on: executor, recorder: recorder)
            let ioB = makeProbedIO(on: executor, recorder: recorder)

            let pipe = try Kernel.Pipe.pipe()
            let ptr = UnsafeMutableRawBufferPointer.allocate(byteCount: 1, alignment: 1)
            defer { unsafe ptr.deallocate() }
            unsafe ptr[0] = 11
            let writeBuf = unsafe Span<Byte>(_unsafeBytes: UnsafeRawBufferPointer(ptr))
            var readBuf = unsafe Span<Byte>.Output(buffer: ptr.assumingMemoryBound(to: Byte.self), initializedCount: 0)

            _ = try await ioA.write(to: pipe.write, from: writeBuf)
            _ = try await ioB.read(from: pipe.read, into: &readBuf)
            #expect(unsafe ptr[0] == 11)

            let ids = recorder.snapshot()
            #expect(ids.count == 2)
            #expect(
                ids[0] == ids[1],
                "ioA write and ioB read on shared executor should observe the same OS thread"
            )
        }

        @Test(.timeLimit(.minutes(1)))
        func `two IOs on DIFFERENT executors land on DIFFERENT OS threads (control)`() async throws {

            let executorA = Thread.Executor()
            defer { executorA.shutdown() }
            let executorB = Thread.Executor()
            defer { executorB.shutdown() }

            let recorder = ThreadRecorder()
            let ioA = makeProbedIO(on: executorA, recorder: recorder)
            let ioB = makeProbedIO(on: executorB, recorder: recorder)

            let pipeA = try Kernel.Pipe.pipe()
            let pipeB = try Kernel.Pipe.pipe()
            let ptr = UnsafeMutableRawBufferPointer.allocate(byteCount: 1, alignment: 1)
            defer { unsafe ptr.deallocate() }
            unsafe ptr[0] = 22
            let writeBuf = unsafe Span<Byte>(_unsafeBytes: UnsafeRawBufferPointer(ptr))
            var readBuf = unsafe Span<Byte>.Output(buffer: ptr.assumingMemoryBound(to: Byte.self), initializedCount: 0)

            _ = try await ioA.write(to: pipeA.write, from: writeBuf)
            _ = try await ioB.write(to: pipeB.write, from: writeBuf)
            _ = try await ioA.read(from: pipeA.read, into: &readBuf)
            readBuf.removeAll()
            _ = try await ioB.read(from: pipeB.read, into: &readBuf)

            let ids = recorder.snapshot()
            #expect(ids.count == 4)

            let aIDs = Set([ids[0], ids[2]])
            let bIDs = Set([ids[1], ids[3]])
            #expect(aIDs.count == 1, "ioA's ops should share one thread")
            #expect(bIDs.count == 1, "ioB's ops should share one thread")
            #expect(aIDs.isDisjoint(with: bIDs), "ioA and ioB should be on different threads")
        }
    }

    private actor SharedExecutorApp {
        let executor: Thread.Executor
        let io: IO<Basic.Capabilities>

        init(executor: Thread.Executor) {
            self.executor = executor
            self.io = IO.blocking(on: executor)
        }
    }

    extension SharedExecutorApp {
        nonisolated var unownedExecutor: UnownedSerialExecutor {
            unsafe io.unownedExecutor
        }

        func roundtrip(
            writeFd: borrowing Kernel.Descriptor,
            readFd: borrowing Kernel.Descriptor,
            value: UInt8
        ) async throws(Basic.Error) -> UInt8 {
            let ptr = UnsafeMutableRawBufferPointer.allocate(byteCount: 1, alignment: 1)
            defer { unsafe ptr.deallocate() }
            unsafe ptr[0] = value
            let writeBuf = unsafe Span<Byte>(_unsafeBytes: UnsafeRawBufferPointer(ptr))
            var readBuf = unsafe Span<Byte>.Output(buffer: ptr.assumingMemoryBound(to: Byte.self), initializedCount: 0)

            _ = try await io.write(to: writeFd, from: writeBuf)
            _ = try await io.read(from: readFd, into: &readBuf)
            return unsafe ptr[0]
        }
    }

    extension Basic.BindingTest.`Zero Hop` {
        @Test(.timeLimit(.minutes(1)))
        func `actor sharing IO's executor lands on the SAME OS thread as a probe IO`() async throws {
            let executor = Thread.Executor()
            defer { executor.shutdown() }

            let recorder = ThreadRecorder()

            let probe = makeProbedIO(on: executor, recorder: recorder)

            let app = SharedExecutorApp(executor: executor)
            let pipe = try Kernel.Pipe.pipe()

            let got = try await app.roundtrip(
                writeFd: pipe.write,
                readFd: pipe.read,
                value: 42
            )
            #expect(got == 42)

            let pipe2 = try Kernel.Pipe.pipe()
            let ptr = UnsafeMutableRawBufferPointer.allocate(byteCount: 1, alignment: 1)
            defer { unsafe ptr.deallocate() }
            unsafe ptr[0] = 1
            let writeBuf = unsafe Span<Byte>(_unsafeBytes: UnsafeRawBufferPointer(ptr))
            var readBuf = unsafe Span<Byte>.Output(buffer: ptr.assumingMemoryBound(to: Byte.self), initializedCount: 0)
            _ = try await probe.write(to: pipe2.write, from: writeBuf)
            _ = try await probe.read(from: pipe2.read, into: &readBuf)

            let ids = recorder.snapshot()
            #expect(ids.count == 2)
            #expect(
                ids[0] == ids[1],
                "probe ops on the executor shared with the app actor should observe one OS thread"
            )
        }
    }

    extension Basic.BindingTest.`Head Of Line` {
        @Test(.timeLimit(.minutes(1)))
        func `ops on a single .blocking() IO serialize on the actor`() async throws {

            let io = IO.blocking()
            let pipeA = try Kernel.Pipe.pipe()
            let pipeB = try Kernel.Pipe.pipe()

            let oneByte = UnsafeMutableRawBufferPointer.allocate(byteCount: 1, alignment: 1)
            defer { unsafe oneByte.deallocate() }
            unsafe oneByte[0] = 99
            let oneByteBuf = unsafe Span<Byte>(_unsafeBytes: UnsafeRawBufferPointer(oneByte))
            do throws(Kernel.IO.Write.Error) {
                _ = try Kernel.IO.Write.write(pipeA.write, from: oneByteBuf)
                _ = try Kernel.IO.Write.write(pipeB.write, from: oneByteBuf)
            } catch {
                Issue.record("pre-fill write failed: \(error)")
                return
            }

            let order = OrderCounter()
            // SAFETY: allocated once and never reassigned; only the one read task for this
            // buffer writes through it, and the deferred deallocate runs after both reads end.
            nonisolated(unsafe) let bufA = UnsafeMutableRawBufferPointer.allocate(byteCount: 1, alignment: 1)
            defer { unsafe bufA.deallocate() }
            // SAFETY: allocated once and never reassigned; only the one read task for this
            // buffer writes through it, and the deferred deallocate runs after both reads end.
            nonisolated(unsafe) let bufB = UnsafeMutableRawBufferPointer.allocate(byteCount: 1, alignment: 1)
            defer { unsafe bufB.deallocate() }

            async let a: Cardinal = {
                let n = unsafe try await io.read(from: pipeA.read, into: bufA)
                order.append(1)
                return n
            }()
            async let b: Cardinal = {
                let n = unsafe try await io.read(from: pipeB.read, into: bufB)
                order.append(2)
                return n
            }()

            _ = try await a
            _ = try await b

            let entries = order.snapshot()
            #expect(entries.count == 2)
            #expect(Set(entries) == Set([1, 2]))
        }
    }
#endif
