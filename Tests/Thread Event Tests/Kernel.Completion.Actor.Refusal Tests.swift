#if Event && Completion
    #if !os(Windows)
        @_spi(Syscall) import Kernel
        import Memory
        import Standard_Library_Extensions_Test_Support
        import Testing
        import Thread

        @testable import Kernel_Completion
        @testable import Thread_Completion

        @Suite
        struct `Kernel.Completion.Actor.Refusal Tests` {

            static func failure(
                _ body: () async throws(Kernel.Completion.Failure) -> Void
            ) async -> Kernel.Completion.Failure? {
                do throws(Kernel.Completion.Failure) {
                    try await body()
                    return nil
                } catch { return error }
            }

            @Test
            func `an operation that waits when the actor shuts down says so, and later ones are refused`() async throws {
                let (actor, backend) = Kernel.Completion.Actor.fake()
                backend.response = { submission in
                    guard case .cancel(let target) = submission.opcode else { return [] }
                    return [Kernel.Completion.Event(token: target, result: .init(rawValue: -125))]
                }
                let waiting = Task.immediate { await Self.failure { () async throws(Kernel.Completion.Failure) in try await actor.submit(.noOperation) { _ in } } }
                _ = await actor.submissions

                await actor.shutdown()

                #expect(await waiting.value == .shutdown)
                let pipe = try Kernel.Pipe.pipe()
                #expect(await Self.failure { () async throws(Kernel.Completion.Failure) in try await actor.submit(.noOperation) { _ in } } == .shutdown)
                #expect(await Self.failure { () async throws(Kernel.Completion.Failure) in try await actor.submit(.noOperation, on: pipe.read) { _ in } } == .shutdown)
            }

            @Test
            func `a submission the driver refuses says why, with a descriptor moved, lent or none`() async throws {
                let (actor, backend) = Kernel.Completion.Actor.fake()
                let pipe = try Kernel.Pipe.pipe()
                let moved = try Kernel.Descriptor.Duplicate.duplicate(pipe.read)

                backend.reject(with: .invalidDescriptor)
                #expect(await Self.failure { () async throws(Kernel.Completion.Failure) in try await actor.submit(.noOperation) { _ in } } == .kernel(.invalidDescriptor))
                backend.reject(with: .invalidDescriptor)
                #expect(await Self.failure { () async throws(Kernel.Completion.Failure) in try await actor.submit(.noOperation, on: pipe.read) { _ in } } == .kernel(.invalidDescriptor))
                backend.reject(with: .invalidDescriptor)
                do throws(Kernel.Completion.Failure) {
                    try await actor.submit(.noOperation, descriptor: moved) { _ in }
                    Issue.record("the driver's refusal was lost")
                } catch { #expect(error == .kernel(.invalidDescriptor)) }

                #expect(await actor.submissions == .zero)
                await actor.shutdown()
            }

            @Test
            func `an operation without a descriptor counts as one submission`() async throws {
                let (actor, backend) = Kernel.Completion.Actor.fake()
                backend.reply = { Kernel.Completion.Event(token: $0.token, result: .init(rawValue: 0)) }

                try await actor.submit(.noOperation) { _ in }

                #expect(await actor.submissions == .one)
                await actor.shutdown()
            }

            @Test
            func `an actor whose last reference goes has closed its driver by then`() {
                for _ in 0..<100 {
                    let driver: Kernel.Completion.Fake
                    do {
                        let (actor, backend) = Kernel.Completion.Actor.fake()
                        driver = backend
                        withExtendedLifetime(actor) {}
                    }
                    #expect(driver.isClosed)
                }
            }

            @Test
            func `an operation on a lent descriptor gives its event back`() async throws {
                let (actor, backend) = Kernel.Completion.Actor.fake()
                backend.reply = { Kernel.Completion.Event(token: $0.token, result: .init(rawValue: 3)) }
                let pipe = try Kernel.Pipe.pipe()

                let value = try await actor.submit(.noOperation, on: pipe.read) { $0.result.value }

                #expect(value == 3)
                #expect(await actor.submissions == .one)
                await actor.shutdown()
            }

            @Test
            func `an operation whose cancel the driver refuses still ends with its own event`() async throws {
                let (actor, backend) = Kernel.Completion.Actor.fake()
                backend.response = { submission in
                    guard case .synchronize = submission.opcode, submission.token == 1 else { return [] }
                    return []
                }
                let call = Task.immediate { await Self.failure { () async throws(Kernel.Completion.Failure) in try await actor.submit(.synchronize) { _ in } } }
                _ = await actor.submissions
                backend.reject(with: .invalidDescriptor)
                await actor.stop(1)

                await actor.dispatch(Kernel.Completion.Event(token: 1, result: .init(rawValue: 0)))

                #expect(await call.value == nil)
                #expect(backend.submissions.count == 1)
                await actor.shutdown()
            }

            @Test
            func `a cancel with no loop left to send it to is dropped`() {
                let state = Kernel.Completion.Actor.State()
                state.submit(cancel: 7)
                #expect(state.submitted == 0)
            }

            @Test
            func `a poll that fails leaves the loop running`() {
                let outcome = Thread.Executor.Completion.Outcome(
                    state: Kernel.Completion.Actor.State(),
                    poll: { (_: (Span<Kernel.Completion.Event>) -> Void) throws(Kernel.Completion.Error) in throw .invalidDescriptor }
                )
                guard case .continue = outcome else {
                    Issue.record("a failed poll stopped the loop")
                    return
                }
            }

            @Test
            func `a result is the bytes it moved, or the failure it carries`() throws {
                #expect(try Kernel.Completion.Event.Result(rawValue: 0).moved() == 0)
                #expect(try Kernel.Completion.Event.Result(rawValue: .max).moved() == 2_147_483_647)
                #expect(throws: Kernel.Completion.Failure.platform(.posix(5))) {
                    try Kernel.Completion.Event.Result(rawValue: -5).moved()
                }
            }

            @Test
            func `each failure to duplicate a descriptor, and each to lease, is a completion failure`() {
                #expect(Kernel.Completion.Failure(Kernel.Descriptor.Duplicate.Error.handle(.invalid)) == .invalidDescriptor)
                #expect(Kernel.Completion.Failure(Kernel.Descriptor.Duplicate.Error.platform(.init(code: .EIO))) == .platform(.EIO))
                #expect(Kernel.Completion.Failure(Kernel.Lease.Error.kernel(.invalidDescriptor)) == .kernel(.invalidDescriptor))
                #expect(Kernel.Completion.Failure(Kernel.Lease.Error.exhausted) == .kernel(.exhausted))
                for error in [Kernel.Lease.Error.absent, .size, .shutdown, .cancelled] {
                    #expect(Kernel.Completion.Failure(error) == .kernel(.invalidSlot))
                }
            }

            #if os(Linux)
                @Test
                func `a series is refused after a shutdown, and when the driver refuses it`() async throws {
                    let (actor, backend) = Kernel.Completion.Actor.fake()
                    let pipe = try Kernel.Pipe.pipe()

                    backend.reject(with: .invalidDescriptor)
                    #expect(await Self.failure { () async throws(Kernel.Completion.Failure) in _ = try await actor.start(.accept, on: pipe.read) } == .kernel(.invalidDescriptor))
                    await actor.shutdown()
                    #expect(await Self.failure { () async throws(Kernel.Completion.Failure) in _ = try await actor.start(.accept, on: pipe.read) } == .shutdown)
                }

                @Test
                func `a send is refused after a shutdown, and when the driver refuses it, and keeps its lease`() async throws {
                    let (actor, backend) = Kernel.Completion.Actor.fake()
                    await actor.pool(count: 1, size: 16)
                    let pipe = try Kernel.Pipe.pipe()
                    var lease = try await actor.lease(minimum: 1)
                    lease.fill { output in output.append(Byte(1)) }

                    backend.reject(with: .invalidDescriptor)
                    await #expect(throws: Kernel.Completion.Failure.kernel(.invalidDescriptor)) {
                        _ = try await actor.send(&lease, on: pipe.write)
                    }
                    #expect(await actor.state.table.withLock { !$0.note(Kernel.Completion.Event(token: 1, result: .init(rawValue: 0), flags: .notice)) })
                    await actor.shutdown()
                    await #expect(throws: Kernel.Completion.Failure.shutdown) {
                        _ = try await actor.send(&lease, on: pipe.write)
                    }
                    #expect(lease.count == 1)
                }

                @Test
                func `a send whose one event has no notice to follow gives the lease back at once`() async throws {
                    let (actor, backend) = Kernel.Completion.Actor.fake()
                    backend.reply = { Kernel.Completion.Event(token: $0.token, result: .init(rawValue: 1)) }
                    await actor.pool(count: 1, size: 16)
                    let pipe = try Kernel.Pipe.pipe()
                    var lease = try await actor.lease(minimum: 1)
                    lease.fill { output in output.append(Byte(1)) }

                    #expect(try await actor.send(&lease, on: pipe.write).result.value == 1)

                    #expect(await actor.notices == .zero)
                    lease.release()
                    await actor.shutdown()
                }

                @Test
                func `a notice that comes before the result is not taken for it`() async throws {
                    let (actor, backend) = Kernel.Completion.Actor.fake()
                    backend.response = { submission in
                        [
                            Kernel.Completion.Event(token: submission.token, result: .init(rawValue: 0), flags: .notice),
                            Kernel.Completion.Event(token: submission.token, result: .init(rawValue: 1)),
                        ]
                    }
                    await actor.pool(count: 1, size: 16)
                    let pipe = try Kernel.Pipe.pipe()
                    var lease = try await actor.lease(minimum: 1)
                    lease.fill { output in output.append(Byte(1)) }

                    #expect(try await actor.send(&lease, on: pipe.write).result.value == 1)

                    #expect(await actor.notices == .one)
                    lease.release()
                    await actor.shutdown()
                }

                @Test
                func `a cancelled send ends with its notice, not before`() async throws {
                    let (actor, backend) = Kernel.Completion.Actor.fake()
                    backend.response = { submission in
                        guard case .cancel(let target) = submission.opcode else { return [] }
                        return [Kernel.Completion.Event(token: target, result: .init(rawValue: -125), flags: .more)]
                    }
                    await actor.pool(count: 1, size: 16)
                    let pipe = Held(try Kernel.Pipe.pipe())
                    let sending = Task { () async throws -> Kernel.Completion.Failure? in
                        var lease = try await actor.lease(minimum: 1)
                        lease.fill { output in output.append(Byte(1)) }
                        unsafe withUnsafeCurrentTask { unsafe $0?.cancel() }
                        do throws(Kernel.Completion.Failure) {
                            _ = try await actor.send(&lease, on: pipe.ends.write)
                            return nil
                        } catch { return error }
                    }
                    await backend.recorded.until { backend.submissions.count >= 2 }
                    #expect(await actor.notices == .zero)

                    await actor.dispatch(Kernel.Completion.Event(token: 1, result: .init(rawValue: 0), flags: .notice))

                    #expect(try await sending.value == .cancelled)
                    #expect(await actor.notices == .one)
                    await actor.shutdown()
                }

                @Test(arguments: [(Int32(-9), Kernel.Completion.Failure.platform(.EBADF)), (1, .kernel(.invalidSlot))])
                func `a receive that fails, or finds no buffer provided, says so`(
                    result: Int32,
                    failure: Kernel.Completion.Failure
                ) async throws {
                    let (actor, backend) = Kernel.Completion.Actor.fake()
                    backend.reply = { Kernel.Completion.Event(token: $0.token, result: .init(rawValue: result), buffer: 0) }
                    let pipe = try Kernel.Pipe.pipe()
                    do throws(Kernel.Completion.Failure) {
                        _ = try await actor.receive(from: pipe.underlying.first)
                        Issue.record("a receive without bytes gave a lease")
                    } catch { #expect(error == failure) }
                    await actor.shutdown()
                }

                @Test
                func `an event of a series given up ends it, also when its buffer is not known`() async throws {
                    let (actor, _) = Kernel.Completion.Actor.fake()
                    let pipe = try Kernel.Pipe.pipe()
                    let series = try await actor.start(.receive(address: 0, length: 0), on: pipe.read)
                    let ending = Task.immediate { await actor.abandon(series) }
                    _ = await actor.submissions

                    await actor.dispatch(Kernel.Completion.Event(token: series.token, result: .init(rawValue: 1), buffer: 0))

                    await ending.value
                    #expect(series.isFinished)
                    await actor.shutdown()
                }

                @Test
                func `events of a series wake its waits one by one, and the last wakes all`() async throws {
                    let (actor, _) = Kernel.Completion.Actor.fake()
                    let pipe = try Kernel.Pipe.pipe()
                    let series = try await actor.start(.accept, on: pipe.read)
                    #expect(!series.isFinished)

                    let first = Task.immediate { try await actor.next(series)?.result.value }
                    _ = await actor.submissions
                    await actor.dispatch(Kernel.Completion.Event(token: series.token, result: .init(rawValue: 4), flags: .more))
                    #expect(try await first.value == 4)

                    await actor.dispatch(Kernel.Completion.Event(token: series.token, result: .init(rawValue: 5)))
                    #expect(!series.isFinished)
                    #expect(try await actor.next(series)?.result.value == 5)
                    #expect(series.isFinished)
                    #expect(try await actor.next(series) == nil)
                    await actor.shutdown()
                }

                @Test
                func `a series gives every event that came before it was asked, in order`() async throws {
                    let (actor, _) = Kernel.Completion.Actor.fake()
                    let pipe = try Kernel.Pipe.pipe()
                    let series = try await actor.start(.accept, on: pipe.read)

                    for value in Int32(4)...6 {
                        await actor.dispatch(Kernel.Completion.Event(token: series.token, result: .init(rawValue: value), flags: .more))
                    }

                    for value in Int32(4)...6 {
                        #expect(try await actor.next(series)?.result.rawValue == value)
                    }
                    #expect(!series.isFinished)
                    await actor.shutdown()
                }

                @Test(.hang)
                func `a shutdown cancels a series and ends a wait on it, also when the driver never answers`() async throws {
                    let (actor, backend) = Kernel.Completion.Actor.fake()
                    let pipe = try Kernel.Pipe.pipe()
                    let series = try await actor.start(.accept, on: pipe.read)
                    let waiting = Task.immediate { await Self.failure { () async throws(Kernel.Completion.Failure) in _ = try await actor.next(series) } }
                    _ = await actor.submissions

                    await actor.shutdown()

                    #expect(await waiting.value == .shutdown)
                    #expect(backend.cancels == [series.token])
                }

                @Test(.hang)
                func `a series released from any thread is cancelled by the loop`() async throws {
                    let (actor, backend) = Kernel.Completion.Actor.fake()
                    let pipe = try Kernel.Pipe.pipe()
                    let series = try await actor.start(.accept, on: pipe.read)

                    actor.release(series)
                    await backend.recorded.until { !backend.cancels.isEmpty }

                    #expect(backend.cancels == [series.token])
                    await actor.shutdown()
                }

                @Test(.enabled(if: Kernel.IO.Uring.isSupported, "the kernel refuses io_uring"), .bug("https://github.com/rule-codes/Issues/issues/428"))
                func `a series given up while events of it wait gives their buffers back`() async throws {
                    let actor = try Kernel.Completion.Actor()
                    try await actor.provide(group: .init(7), count: 1, size: 256)
                    let pair = try `Kernel.Completion.Actor.Send Tests`.pair()
                    let series = try await actor.start(.receive(address: 0, length: 0), on: pair.server, group: .init(7), flags: .bufferSelect)
                    try `Kernel.Lease Tests`.write(`Kernel.Lease Tests`.message, to: pair.client)
                    while series.state.withLock({ $0.events.isEmpty }) {
                        try await Task.sleep(for: .milliseconds(1))
                    }

                    await actor.abandon(series)

                    try `Kernel.Lease Tests`.write(`Kernel.Lease Tests`.message, to: pair.client)
                    let lease = try await actor.receive(from: try Kernel.Descriptor.Duplicate.duplicate(pair.server))
                    switch consume lease {
                    case .some(let lease): #expect(lease.count == 5)
                    case .none: Issue.record("the buffer did not come back")
                    }
                    await actor.shutdown()
                }
            #endif

            final class Held: Sendable {
                let ends: Kernel.Pipe.Descriptors
                init(_ ends: consuming Kernel.Pipe.Descriptors) { self.ends = ends }
            }
        }

        extension Kernel.Completion.Fake {

            fileprivate var cancels: [Kernel.Completion.Token] {
                submissions.compactMap { submission in
                    guard case .cancel(let target) = submission.opcode else { return nil }
                    return target
                }
            }
        }

        extension Kernel.Completion.Actor {

            fileprivate func stop(_ token: Kernel.Completion.Token) {
                state.cancel(token)
            }

            fileprivate func dispatch(_ event: Kernel.Completion.Event) {
                state.dispatch([event].span)
            }
        }
    #endif
#endif
