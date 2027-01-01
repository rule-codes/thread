#if Event && Completion
    import Kernel_Event

    #if os(Linux)
        import Linux_Kernel
        import Standard_Library_Extensions_Test_Support
        import Testing

        @_spi(Syscall) @testable import Kernel
        @testable import Thread_Completion

        @Suite(.serialized, .enabled(if: Kernel.IO.Uring.isSupported, "the kernel refuses io_uring"), .hang)
        struct `Kernel.Completion.Actor.Cancellation Tests` {

            @Test
            func `a task cancelled before it submits or waits on a series is told so`() async throws {
                let actor = try Kernel.Completion.Actor()
                let pipe = Held(try Kernel.Pipe.pipe())
                let listener = Held.Listener(try `Kernel.Completion.Actor.Series Tests`.listener())
                let series = try await actor.start(.accept, on: listener.descriptor)

                let cancelled = Task { () async -> [Kernel.Completion.Failure] in
                    unsafe withUnsafeCurrentTask { unsafe $0?.cancel() }
                    var failures: [Kernel.Completion.Failure] = []
                    do throws(Kernel.Completion.Failure) {
                        try await actor.submit(.readiness(events: .read), on: pipe.pipe.read) { _ in }
                    } catch { failures.append(error) }
                    do throws(Kernel.Completion.Failure) {
                        _ = try await actor.next(series)
                    } catch { failures.append(error) }
                    return failures
                }

                #expect(await cancelled.value == [.cancelled, .cancelled])
                actor.release(series)
                await actor.shutdown()
            }

            @Test
            func `a send of a cancelled task ends and gives the lease back`() async throws {
                let actor = try Kernel.Completion.Actor()
                await actor.pool(count: 1, size: 4096)
                let pair = Held.Pair(try `Kernel.Completion.Actor.Send Tests`.pair())

                let sending = Task { () async throws -> Int in
                    var lease = try await actor.lease(minimum: 16)
                    lease.fill { output in output.append(Byte(1)) }
                    unsafe withUnsafeCurrentTask { unsafe $0?.cancel() }
                    do throws(Kernel.Completion.Failure) {
                        _ = try await actor.send(&lease, on: pair.pair.client)
                    } catch {
                        #expect(error == .cancelled)
                    }
                    let count = Int(clamping: lease.count)
                    lease.release()
                    return count
                }

                #expect(try await sending.value == 1)
                await actor.shutdown()
            }

            @Test(.bug("https://github.com/rule-codes/Issues/issues/428"))
            func `a completion that is in the queue when a series is asked is taken at once`() async throws {
                let actor = try Kernel.Completion.Actor()
                let listener = Held.Listener(try `Kernel.Completion.Actor.Series Tests`.listener())
                let port = try `Kernel.Completion.Actor.Series Tests`.port(of: listener.descriptor)

                let series = try await actor.start(.accept, on: listener.descriptor)
                try await Task.sleep(for: .milliseconds(20))

                let value = try await actor.acceptNext(series, port: port)

                #expect(value != nil)
                await actor.abandon(series)
                await actor.shutdown()
            }

            @Test
            func `the actor runs on its executor, counts the jobs that hop to it and names its buffer group`() async throws {
                let actor = try Kernel.Completion.Actor()
                _ = actor.hops
                #expect(await actor.group == .none)

                #expect(actor.hops >= 1)
                #expect(actor.executor.isIsolatingCurrentContext() != true)
                await actor.shutdown()
            }

            @Test
            func `a failed duplicate of a descriptor is a completion failure`() {
                #expect(Kernel.Completion.Failure(Kernel.Descriptor.Duplicate.Error.tooManyOpen) == .tooManyOpen)
            }

            final class Held: Sendable {
                let pipe: Kernel.Pipe.Descriptors
                init(_ pipe: consuming Kernel.Pipe.Descriptors) { self.pipe = pipe }

                final class Listener: Sendable {
                    let descriptor: Kernel.Descriptor
                    init(_ descriptor: consuming Kernel.Descriptor) { self.descriptor = descriptor }
                }

                final class Pair: Sendable {
                    let pair: `Kernel.Completion.Actor.Send Tests`.Pair
                    init(_ pair: consuming `Kernel.Completion.Actor.Send Tests`.Pair) { self.pair = pair }
                }
            }
        }

        extension Kernel.Completion.Actor {

            fileprivate func acceptNext(
                _ series: Series,
                port: IETF.RFC.`768`.Port
            ) async throws -> Int32? {
                let client = try `Kernel.Completion.Actor.Series Tests`.Client(port: port)
                let event = try await next(series)
                withExtendedLifetime(client) {}
                guard let value = event?.result.value else { return nil }
                _ = Kernel.Descriptor(_rawValue: value)
                return value
            }
        }
    #endif
#endif
