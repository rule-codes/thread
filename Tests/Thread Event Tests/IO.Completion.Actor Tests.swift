#if Event && Completion
    import Kernel_Event
    import Buffer
    import Kernel
    import Synchronization
    import Thread
    #if !os(Windows)

        import Standard_Library_Extensions_Test_Support
        import Testing
        @testable import Thread_Event
        @testable import Thread_Completion
        @_spi(Syscall) import Kernel_Completion
        import Memory
        import Span

        extension Kernel.Completion.Actor {
            @Suite(
                .disabled(
                    if: Toolchain.hasTaggedMetadataSIGSEGV,

                )
            )
            struct `Test` {

                @Suite struct `Unit` {

                    @Test(.hang) func `init with fake kernel boots executor`() async {
                        let (actor, backend) = Kernel.Completion.Actor.fake()
                        #expect(!backend.isClosed)
                        _ = actor
                    }

                    @Test(.hang) func `deinit shuts down backend`() async {
                        let backend: Kernel.Completion.Fake
                        do {
                            let (actor, b) = Kernel.Completion.Actor.fake()
                            backend = b
                            #expect(!backend.isClosed)
                            _ = actor
                        }
                        #expect(backend.closed(timeout: .seconds(2)))
                    }

                    @Test(.hang) func `submit records in backend`() async throws {
                        let (actor, backend) = Kernel.Completion.Actor.fake()
                        backend.reply = { submission in
                            Kernel.Completion.Event(
                                token: submission.token,
                                result: .init(rawValue: 0)
                            )
                        }
                        let pipe = try Kernel.Pipe.pipe()
                        _ = try await actor.ready(from: pipe.read, interest: .read)
                        #expect(backend.submissions.count >= 1)
                    }

                    @Test(.hang) func `flush is called after submit`() async throws {
                        let (actor, backend) = Kernel.Completion.Actor.fake()
                        backend.reply = { submission in
                            Kernel.Completion.Event(
                                token: submission.token,
                                result: .init(rawValue: 0)
                            )
                        }
                        let pipe = try Kernel.Pipe.pipe()
                        _ = try await actor.ready(from: pipe.read, interest: .read)
                        #expect(backend.flushes >= 1)
                    }

                    @Test(.hang) func `ID generation is monotonic`() async throws {
                        let (actor, backend) = Kernel.Completion.Actor.fake()
                        backend.reply = { submission in
                            Kernel.Completion.Event(
                                token: submission.token,
                                result: .init(rawValue: 0)
                            )
                        }
                        let pipe = try Kernel.Pipe.pipe()
                        _ = try await actor.ready(from: pipe.read, interest: .read)
                        _ = try await actor.ready(from: pipe.read, interest: .read)
                        let subs = backend.submissions
                        #expect(subs.count >= 2)
                        #expect(subs[0].token != subs[1].token)
                    }
                }

                @Suite struct `Edge Case` {

                    @Test(.hang)
                    func `rejected submission throws the kernel error`() async throws {
                        let (actor, backend) = Kernel.Completion.Actor.fake()
                        backend.reject(with: .invalidDescriptor)
                        let pipe = try Kernel.Pipe.pipe()
                        await #expect(throws: Kernel.Completion.Failure.kernel(.invalidDescriptor)) {
                            try await actor.ready(from: pipe.read, interest: .read)
                        }
                        #expect(backend.submissions.isEmpty)
                    }

                    @Test(.hang)
                    func `a full submission queue is flushed and the submission tried again`() async throws {
                        let (actor, backend) = Kernel.Completion.Actor.fake()
                        backend.reply = { submission in
                            Kernel.Completion.Event(
                                token: submission.token,
                                result: .init(rawValue: 0)
                            )
                        }
                        backend.reject(with: .submissionQueueFull)
                        let pipe = try Kernel.Pipe.pipe()
                        _ = try await actor.ready(from: pipe.read, interest: .read)
                        #expect(backend.submissions.count == 1)
                    }

                    @Test(.hang)
                    func `success completion after cancel began reaches the caller`() async throws {
                        let (actor, backend) = Kernel.Completion.Actor.fake()
                        backend.response = { submission in
                            guard case .cancel(let target) = submission.opcode else { return [] }
                            return [
                                Kernel.Completion.Event(token: target, result: .init(rawValue: 7)),
                                Kernel.Completion.Event(token: submission.token, result: .init(rawValue: 0)),
                            ]
                        }
                        let call = Task { () async -> Result<Int32, Kernel.Completion.Failure> in
                            do throws(Kernel.Completion.Failure) {
                                return .success(try await actor.submit(.noOperation) { $0.result.rawValue })
                            } catch {
                                return .failure(error)
                            }
                        }
                        await backend.recorded.until { !backend.submissions.isEmpty }
                        call.cancel()

                        #expect(await call.value == .success(7))
                        guard case .cancel = backend.submissions[1].opcode else {
                            Issue.record("expected a cancel submission")
                            return
                        }
                    }

                    @Test(.hang)
                    func `error completion after cancel began throws cancelled`() async throws {
                        let (actor, backend) = Kernel.Completion.Actor.fake()
                        backend.response = { submission in
                            guard case .cancel(let target) = submission.opcode else { return [] }
                            return [
                                Kernel.Completion.Event(token: target, result: .init(rawValue: -125)),
                                Kernel.Completion.Event(token: submission.token, result: .init(rawValue: 0)),
                            ]
                        }
                        let call = Task { () async -> Result<Int32, Kernel.Completion.Failure> in
                            do throws(Kernel.Completion.Failure) {
                                return .success(try await actor.submit(.noOperation) { $0.result.rawValue })
                            } catch {
                                return .failure(error)
                            }
                        }
                        await backend.recorded.until { !backend.submissions.isEmpty }
                        call.cancel()

                        #expect(await call.value == .failure(.cancelled))
                        #expect(backend.submissions.count == 2)
                    }

                    @Test(.hang) func `error CQE maps to Basic.Error`() async throws {
                        let (actor, backend) = Kernel.Completion.Actor.fake()
                        backend.reply = { submission in
                            Kernel.Completion.Event(
                                token: submission.token,
                                result: .init(rawValue: -9)
                            )
                        }
                        let pipe = try Kernel.Pipe.pipe()
                        let readBuf = UnsafeMutableRawBufferPointer.allocate(
                            byteCount: 64,
                            alignment: 1
                        )
                        defer { unsafe readBuf.deallocate() }
                        var buffer = unsafe Span<Byte>.Output(buffer: readBuf.assumingMemoryBound(to: Byte.self), initializedCount: 0)
                        do {
                            _ = try await actor.read(from: pipe.read, into: &buffer)
                            Issue.record("expected Basic.Error")
                        } catch {

                        }
                    }
                }
            }
        }

    #endif
#endif
