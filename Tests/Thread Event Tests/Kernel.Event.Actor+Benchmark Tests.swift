#if Event && Completion
    import Kernel_Event

    #if !os(Windows)
        import Benchmark
        import Kernel
        import Testing
        #if os(Linux)
            import Linux_Kernel
        #endif

        @testable import Thread_Event
        @testable import Thread_Completion

        extension Kernel.Event.Actor {
            func touch() {}
        }

        extension Kernel.Completion.Actor {
            func touch() {}
        }

        extension Kernel.Event.Actor.Test {
            @Suite(.serialized)
            struct Performance {}
        }

        extension IO where Capabilities == Basic.Capabilities {

            func rounds(_ count: Int) async throws {
                let pipe = try Kernel.Pipe.pipe()
                try Kernel.File.Control.set(pipe.read, blocking: .disabled)
                try Kernel.File.Control.set(pipe.write, blocking: .disabled)
                let byte = UnsafeMutableRawBufferPointer.allocate(byteCount: 1, alignment: 1)
                defer { unsafe byte.deallocate() }
                unsafe byte[0] = 0x42
                for _ in 0..<count {
                    _ = unsafe try await write(to: pipe.write, from: UnsafeRawBufferPointer(byte))
                    _ = unsafe try await read(from: pipe.read, into: byte)
                }
            }
        }

        extension Kernel.Event.Actor.Test.Performance {

            @Test(.timeLimit(.minutes(2)))
            func `benchmark: a write and a read of one byte on the event loop`() async throws {
                let actor = try Kernel.Event.Actor()
                let io = IO.events(on: actor)
                let operations = 1_000
                let receipt = try await Measure.run("event loop, write and read", operations: operations) {
                    Measure.block {
                        await #expect(throws: Never.self) { try await io.rounds(operations) }
                    }
                }
                await actor.shutdown()
                #expect(receipt.measurement.values.count == 10)
            }

            @Test(.timeLimit(.minutes(2)))
            func `benchmark: 8 producers call the event loop's actor`() async throws {
                let actor = try Kernel.Event.Actor()
                let receipt = try await Measure.run("event loop executor, 8 producers", operations: 8_000) {
                    Measure.block {
                        await withTaskGroup(of: Void.self) { group in
                            for _ in 0..<8 {
                                group.addTask {
                                    for _ in 0..<1_000 { await actor.touch() }
                                }
                            }
                        }
                    }
                }
                await actor.shutdown()
                #expect(receipt.measurement.values.count == 10)
            }
        }

        #if os(Linux)
            extension Kernel.Completion.Actor.Test {
                @Suite(.serialized, .enabled(if: Kernel.IO.Uring.isSupported, "the kernel refuses io_uring"))
                struct Performance {}
            }

            extension Kernel.Completion.Actor.Test.Performance {

                @Test(.timeLimit(.minutes(2)))
                func `benchmark: a write and a read of one byte on the completion loop`() async throws {
                    let actor = try Kernel.Completion.Actor()
                    let io = IO.completions(on: actor)
                    let operations = 1_000
                    let receipt = try await Measure.run("completion loop, write and read", operations: operations) {
                        Measure.block {
                            await #expect(throws: Never.self) { try await io.rounds(operations) }
                        }
                    }
                    #expect(receipt.measurement.values.count == 10)
                }

                @Test(.timeLimit(.minutes(2)))
                func `benchmark: 8 producers call the completion loop's actor`() async throws {
                    let actor = try Kernel.Completion.Actor()
                    let receipt = try await Measure.run("completion loop executor, 8 producers", operations: 8_000) {
                        Measure.block {
                            await withTaskGroup(of: Void.self) { group in
                                for _ in 0..<8 {
                                    group.addTask {
                                        for _ in 0..<1_000 { await actor.touch() }
                                    }
                                }
                            }
                        }
                    }
                    await actor.shutdown()
                    #expect(receipt.measurement.values.count == 10)
                }
            }
        #endif
    #endif
#endif
