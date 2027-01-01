#if Event && Completion
    import Kernel_Event

    #if os(Linux)
        import Linux_Kernel
        import Standard_Library_Extensions_Test_Support
        import Testing

        @_spi(Syscall) @testable import Kernel
        @testable import Thread_Completion

        @Suite(.serialized, .enabled(if: Kernel.IO.Uring.isSupported, "the kernel refuses io_uring"))
        struct `Kernel.Completion.Actor.Series Tests` {

            final class Client: Sendable {

                let descriptor: Kernel.Descriptor

                init(port: IETF.RFC.`768`.Port) throws {
                    let socket = try Kernel.Socket.Create.create(domain: .inet, kind: .stream)
                    try Kernel.Socket.Connect.connect(
                        socket,
                        address: Kernel.Socket.Address.IPv4.loopback(port: port)
                    )
                    self.descriptor = socket
                }
            }

            static func listener() throws -> Kernel.Descriptor {
                let listener = try Kernel.Socket.Create.create(domain: .inet, kind: .stream)
                try Kernel.Socket.Bind.bind(listener, address: Kernel.Socket.Address.IPv4.loopback(port: 0))
                try Kernel.Socket.Listen.listen(listener)
                return listener
            }

            static func port(of listener: borrowing Kernel.Descriptor) throws -> IETF.RFC.`768`.Port {
                try #require(try Kernel.Socket.Name.local(listener).address.ipv4?.port)
            }

            @Test(.hang)
            func `one multishot accept gives every connection, and a cancel ends the series`() async throws {
                let actor = try Kernel.Completion.Actor()
                let listener = try Self.listener()
                let port = try Self.port(of: listener)
                let series = try await actor.start(.accept, on: listener)
                let submitted = await actor.submissions

                var clients: [Client] = []
                for _ in 0..<3 {
                    clients.append(try Client(port: port))
                    let event = try #require(try await actor.next(series))
                    #expect(event.flags.contains(.more))
                    let value = try #require(event.result.value)
                    _ = Kernel.Descriptor(_rawValue: value)
                }
                #expect(await actor.submissions == submitted)

                await actor.cancel(series)
                await #expect(throws: Kernel.Completion.Failure.cancelled) {
                    _ = try await actor.next(series)
                }
                #expect(series.isFinished)
                #expect(try await actor.next(series) == nil)
                clients.removeAll()
                _ = consume listener
            }

            @Test(.hang)
            func `an abandoned series closes what it accepted and leaves no connection open`() async throws {
                let actor = try Kernel.Completion.Actor()
                let listener = try Self.listener()
                let port = try Self.port(of: listener)
                let series = try await actor.start(.accept, on: listener)
                let client = try Client(port: port)
                await actor.abandon(series)
                _ = consume listener

                let buffer = UnsafeMutableRawBufferPointer.allocate(byteCount: 1, alignment: 1)
                defer { unsafe buffer.deallocate() }
                do throws(Kernel.IO.Read.Error) {
                    let count = unsafe try Kernel.IO.Read.read(client.descriptor, into: buffer)
                    #expect(count == 0, "the accepted end was closed, so the client reads end of stream")
                } catch {
                    #expect(error.code == .ECONNRESET, "the connection was never accepted, so closing the listener resets it")
                }
            }

            @Test(.hang, .bug("https://github.com/rule-codes/Issues/issues/428"))
            func `a shutdown ends every wait and refuses new ones, and a series is still given up`() async throws {
                let actor = try Kernel.Completion.Actor()
                let listener = try Self.listener()
                let series = try await actor.start(.accept, on: listener)
                let accepting = Task { () async -> Kernel.Completion.Failure? in
                    do throws(Kernel.Completion.Failure) {
                        _ = try await actor.next(series)
                        return nil
                    } catch { return error }
                }
                let end = Reading(try Kernel.Pipe.pipe())
                let reading = Task { () async -> Kernel.Completion.Failure? in
                    do throws(Kernel.Completion.Failure) {
                        try await actor.submit(.readiness(events: .read), on: end.pipe.read) { _ in }
                        return nil
                    } catch { return error }
                }
                while await actor.submissions < 2 {
                    try await Task.sleep(for: .milliseconds(1))
                }
                await actor.shutdown()
                #expect(await accepting.value == .shutdown)
                #expect(await reading.value == .shutdown)
                await #expect(throws: Kernel.Completion.Failure.shutdown) {
                    try await actor.submit(.noOperation) { _ in }
                }
                await actor.abandon(series)
            }

            @Test(.hang)
            func `a cancelled wait ends, also when the next wait takes the wakeup that told of it`() async throws {
                let actor = try Kernel.Completion.Actor()
                let listener = try Self.listener()
                let first = try await actor.start(.accept, on: listener)
                let second = try await actor.start(.accept, on: listener)
                let waiting = Task.immediate { () async -> Kernel.Completion.Failure? in
                    do throws(Kernel.Completion.Failure) {
                        _ = try await actor.next(first)
                        return nil
                    } catch { return error }
                }
                _ = await actor.submissions
                let registered = first.state.withLock({ unsafe !$0.waiters.isEmpty })
                #expect(registered)
                let other = Task { await actor.wait(for: second, afterCancelling: waiting) }
                #expect(await waiting.value == .cancelled)
                await actor.cancel(second)
                #expect(await other.value == .cancelled)
                _ = consume listener
            }

            @Test(.hang)
            func `more operations in one turn than the queue holds all complete`() async throws {
                let actor = try Kernel.Completion.Actor()
                let count = try await Task(executorPreference: actor.executor) {
                    try await withThrowingTaskGroup(of: Void.self, returning: Int.self) { group in
                        for _ in 0..<1000 {
                            group.addTask { try await actor.submit(.noOperation) { _ in } }
                        }
                        var count = 0
                        for try await _ in group { count += 1 }
                        return count
                    }
                }.value
                #expect(count == 1000)
            }

            final class Reading: Sendable {
                let pipe: Kernel.Pipe.Descriptors
                init(_ pipe: consuming Kernel.Pipe.Descriptors) { self.pipe = pipe }
            }
        }

        extension Kernel.Completion.Actor {

            fileprivate func wait(
                for series: Series,
                afterCancelling waiting: Task<Kernel.Completion.Failure?, Never>
            ) async -> Kernel.Completion.Failure? {
                waiting.cancel()
                do throws(Kernel.Completion.Failure) {
                    _ = try await next(series)
                    return nil
                } catch { return error }
            }
        }
    #endif
#endif
