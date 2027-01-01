#if Event
    import Kernel_Event

    #if !os(Windows)
        import Byte
        import Clock_Concurrency
        @_spi(Syscall) import Kernel
        import Stream
        import Stream_Test_Support
        import Standard_Library_Extensions_Test_Support
        import Testing
        import Thread_Event_Stream

        #if canImport(Darwin)
            import Darwin
        #elseif canImport(Glibc)
            import Glibc
        #elseif canImport(Musl)
            import Musl
        #endif

        extension Kernel.Descriptor {
            @Suite(.hang)
            struct Streams {
                typealias Pair = Stream.Laws.Pair<Kernel.Descriptor.Reader, Kernel.Descriptor.Writer>

                static func pipes() async throws(Kernel.Event.Failure) -> Pair {
                    let events = try Kernel.Event.Actor.shared()
                    func pipe() async throws(Kernel.Event.Failure) -> Stream.Duplex<Kernel.Descriptor.Reader, Kernel.Descriptor.Writer> {
                        let ends: Kernel.Pipe.Descriptors
                        do throws(Kernel.Pipe.Error) { ends = try Kernel.Pipe.pipe() } catch { throw .right(.invalidDescriptor) }
                        let descriptors = ends.underlying
                        let reader = try await Kernel.Descriptor.Reader(descriptors.first, on: events)
                        let writer = try await Kernel.Descriptor.Writer(descriptors.second, on: events)
                        return Stream.Duplex(reader: reader, writer: writer)
                    }
                    let forth = try await pipe()
                    let back = try await pipe()
                    return Pair(
                        first: Stream.Duplex(reader: back.reader, writer: forth.writer),
                        second: Stream.Duplex(reader: forth.reader, writer: back.writer)
                    )
                }

                static func kind(_ failure: Kernel.Event.Failure) -> Stream.Laws.Kind {
                    switch failure {
                    case .left(.cancelled): .cancelled
                    case .right(.writeClosed): .closed
                    default: .other
                    }
                }

                @Test
                func `pipes keep every law of a stream`() async {
                    let violations = await Stream.Laws.violations(
                        traits: Stream.Laws.Traits<Kernel.Descriptor.Reader, Kernel.Descriptor.Writer>(
                            tellsCut: false,
                            stall: 1_048_576,
                            read: Self.kind,
                            write: Self.kind
                        ),
                        of: Self.pipes
                    )
                    #expect(violations.isEmpty, "\(violations)")
                }

                @Test
                func `a read with no room gives no bytes and is not the end, and one on a write end says why`() async throws {
                    let events = try Kernel.Event.Actor.shared()
                    let pipe = try Kernel.Pipe.pipe()
                    let ends = pipe.underlying
                    let reading = try await events.register(ends.first, for: .read)
                    var full = OutputSpan<Byte>()
                    let end: Void? = try await reading.read(into: &full)
                    #expect(end == nil)

                    let writing = try await events.register(ends.second, for: .write)
                    let bytes = UnsafeMutableBufferPointer<Byte>.allocate(capacity: 4)
                    defer { unsafe bytes.deallocate() }
                    var room = unsafe OutputSpan<Byte>(buffer: bytes, initializedCount: 0)
                    do throws(Kernel.Event.Failure) {
                        _ = try await writing.read(into: &room)
                        Issue.record("the write end of a pipe was read")
                    } catch { #expect(error == .right(.platform(.EBADF))) }
                }

                @Test
                func `many tasks that write to one full descriptor are all woken`() async throws {
                    let events = try Kernel.Event.Actor.shared()
                    let pipe = try Kernel.Pipe.pipe()
                    let ends = pipe.underlying
                    var reader = try await Kernel.Descriptor.Reader(ends.first, on: events)
                    let writing = try await events.register(ends.second, for: .write)
                    let total = try await withThrowingTaskGroup(of: Int.self) { group in
                        for seed in UInt(0)..<8 {
                            group.addTask {
                                for _ in 0..<20 { try await writing.write(Stream.Laws.pattern(10_000, seed: seed + 1).span) }
                                return 0
                            }
                        }
                        var received = 0
                        while received < 1_600_000 {
                            received += try await Stream.Laws.read(once: &reader, maximum: 4096).bytes.count
                        }
                        try await group.waitForAll()
                        return received
                    }
                    #expect(total == 1_600_000)
                    await reader.close()
                }

                @Test
                func `a write to a pipe that nobody reads fails instead of ending the process`() async throws {
                    let events = try Kernel.Event.Actor.shared()
                    let pipe = try Kernel.Pipe.pipe()
                    let ends = pipe.underlying
                    let reader = try await Kernel.Descriptor.Reader(ends.first, on: events)
                    var writer = try await Kernel.Descriptor.Writer(ends.second, on: events)
                    await reader.close()
                    await #expect(throws: Kernel.Event.Failure.right(.writeClosed)) {
                        try await writer.write([Byte(bitPattern: 1)].span)
                    }
                    await writer.close()
                }

                @Test
                func `a descriptor is closed when close returns`() async throws {
                    let events = try Kernel.Event.Actor.shared()
                    for _ in 0..<500 {
                        let pipe = try Kernel.Pipe.pipe()
                        let ends = pipe.underlying
                        let number = ends.first._rawValue
                        let open = Self.file(number)
                        let reader = try await Kernel.Descriptor.Reader(ends.first, on: events)
                        let writer = try await Kernel.Descriptor.Writer(ends.second, on: events)
                        await reader.close()
                        #expect(open != nil)
                        #expect(Self.file(number) != open)
                        await writer.close()
                    }
                }

                @Test
                func `a writer's descriptor is closed when finish returns, without another turn of the loop`() async throws {
                    let events = try Kernel.Event.Actor()
                    #expect(try await events.closesOnFinish())
                    await events.shutdown()
                }

                @Test
                func `a descriptor number that is used again gets its own events`() async throws {
                    let events = try Kernel.Event.Actor.shared()
                    for round in 0..<2_000 {
                        let pipe = try Kernel.Pipe.pipe()
                        let ends = pipe.underlying
                        var reader = try await Kernel.Descriptor.Reader(ends.first, on: events)
                        var writer = try await Kernel.Descriptor.Writer(ends.second, on: events)
                        let byte = Byte(bitPattern: UInt8(truncatingIfNeeded: round))
                        async let sent: Void = writer.write([byte].span)
                        let got = try await Stream.Laws.read(once: &reader, maximum: 8)
                        try await sent
                        #expect(got.bytes == [byte])
                        if round.isMultiple(of: 2) { await reader.close() }
                    }
                }

                @Test
                func `a deadline ends a read that waits, and the reader is usable after it`() async throws {
                    var pair = try await Self.pipes()
                    let clock = Clock.Test()
                    let passing = Task {
                        try await clock.asleep()
                        await clock.advance(by: .milliseconds(20))
                    }
                    await #expect(throws: Clock.Interruption<Kernel.Event.Failure>.expired(.left(.cancelled))) {
                        _ = try await clock.within(.milliseconds(20)) { () async throws(Kernel.Event.Failure) in
                            try await Stream.Laws.read(once: &pair.second.reader, maximum: 8).bytes
                        }
                    }
                    try await passing.value
                    try await pair.first.writer.write([Byte(bitPattern: 7)].span)
                    let got = try await Stream.Laws.read(once: &pair.second.reader, maximum: 8)
                    #expect(got.bytes == [Byte(bitPattern: 7)])
                }

                @Test(.bug("https://github.com/rule-codes/Issues/issues/428"))
                func `the end of the loop ends a read that waits`() async throws {
                    let events = try Kernel.Event.Actor()
                    let pipe = try Kernel.Pipe.pipe()
                    let ends = pipe.underlying
                    let reading = try await events.register(ends.first, for: .read)
                    let task = Task { () async -> Kernel.Event.Failure? in
                        do throws(Kernel.Event.Failure) {
                            let _: Void = try await reading.perform(for: .read) { _ in nil }
                            return nil
                        } catch {
                            return error
                        }
                    }
                    try await Task.sleep(for: .milliseconds(20))
                    await events.shutdown()
                    #expect(await task.value == .left(.shutdown))
                }
            }
        }

        extension Kernel.Event.Actor {

            fileprivate func closesOnFinish() async throws -> Bool {
                let pipe = try Kernel.Pipe.pipe()
                let ends = pipe.underlying
                let number = ends.second._rawValue
                let open = Kernel.Descriptor.Streams.file(number)
                let writer = try await Kernel.Descriptor.Writer(ends.second, on: self)
                try await writer.finish([Byte(bitPattern: 1)].span, ())
                return open != nil && Kernel.Descriptor.Streams.file(number) != open
            }
        }

        extension Kernel.Descriptor.Streams {

            struct File: Equatable {
                let device: UInt64
                let inode: UInt64
            }

            static func file(_ number: Int32) -> File? {
                var status = stat()
                guard unsafe fstat(number, &status) == 0 else { return nil }
                return File(device: UInt64(truncatingIfNeeded: status.st_dev), inode: UInt64(truncatingIfNeeded: status.st_ino))
            }
        }
    #endif
#endif
