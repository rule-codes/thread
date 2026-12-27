#if Event
    #if os(Linux) || os(macOS)
        import Kernel
        import Kernel_Event
        import Testing
        import Thread_Event

        @Suite
        struct `Kernel.Event.Actor Tests` {

            @Test
            func `waits on the ids of running processes end once each process ends`() async throws {
                let actor = try Kernel.Event.Actor()
                let children = try [Child(), Child(), Child()]

                let outcomes = try await actor.waitWhileRunning(for: children)

                #expect(outcomes == [nil, nil, nil])
                await actor.shutdown()
            }

            @Test
            func `a cancelled wait on the id of a running process says so`() async throws {
                let actor = try Kernel.Event.Actor()
                let child = try Child()

                #expect(await actor.cancelWait(for: child) == .left(.cancelled))

                try child.end()
                try child.reap()
                await actor.shutdown()
            }

            #if os(Linux)
                @Test
                func `a wait on a process descriptor ends once the process ends, and leaves nothing registered`() async throws {
                    let actor = try Kernel.Event.Actor()
                    let child = try Child()

                    try child.end()
                    try await actor.wait(exit: child.descriptor)

                    try await actor.probe(child)
                    try child.reap()
                    await actor.shutdown()
                }

                @Test
                func `many tasks may wait for one process on one descriptor`() async throws {
                    let actor = try Kernel.Event.Actor()
                    let child = try Child()

                    let outcomes = try await actor.waitTogether(3, for: child)

                    #expect(outcomes == [nil, nil, nil])
                    try await actor.probe(child)
                    await actor.shutdown()
                }

                @Test
                func `a cancelled wait leaves nothing registered`() async throws {
                    let actor = try Kernel.Event.Actor()
                    let child = try Child()

                    let failures = await actor.cancelWaits(2, for: child)

                    #expect(failures == [.left(.cancelled), .left(.cancelled)])
                    try await actor.probe(child)
                    try child.end()
                    try child.reap()
                    await actor.shutdown()
                }

                @Test
                func `a wait on a descriptor that is not open says so`() async throws {
                    let actor = try Kernel.Event.Actor()

                    await #expect(throws: Kernel.Event.Failure.self) {
                        try await actor.wait(exit: Kernel.Descriptor.invalid)
                    }

                    await actor.shutdown()
                }

                @Test
                func `a wait on a process id ends once the process ends`() async throws {
                    let actor = try Kernel.Event.Actor()
                    let child = try Child()
                    try child.end()

                    try await actor.wait(exit: child.id)

                    try child.reap()
                    await actor.shutdown()
                }
            #endif
        }

        extension Kernel.Event.Actor {

            fileprivate func waitWhileRunning(for children: [Child]) async throws -> [Kernel.Event.Failure?] {
                var waits: [Task<Kernel.Event.Failure?, Never>] = []
                for child in children { waits.append(started(child.id)) }
                for child in children { try child.end() }
                var outcomes: [Kernel.Event.Failure?] = []
                for wait in waits { outcomes.append(await wait.value) }
                for child in children { try child.reap() }
                return outcomes
            }

            fileprivate func cancelWait(for child: Child) async -> Kernel.Event.Failure? {
                let wait = started(child.id)
                wait.cancel()
                return await wait.value
            }

            private func started(_ process: ISO.`9945`.Kernel.Process.ID) -> Task<Kernel.Event.Failure?, Never> {
                Task.immediate { () async -> Kernel.Event.Failure? in
                    _ = self.executor
                    do throws(Kernel.Event.Failure) {
                        try await self.wait(exit: process)
                        return nil
                    } catch {
                        return error
                    }
                }
            }

            #if os(Linux)
                fileprivate func probe(_ child: Child) throws(Kernel.Event.Failure) {
                    let registration = try register(lent: child.descriptor)
                    deregister(registration, lent: child.descriptor)
                }

                fileprivate func waitTogether(_ count: Int, for child: Child) async throws -> [Kernel.Event.Failure?] {
                    var waits: [Task<Kernel.Event.Failure?, Never>] = []
                    for _ in 0..<count { waits.append(started(child)) }
                    try child.end()
                    var outcomes: [Kernel.Event.Failure?] = []
                    for wait in waits { outcomes.append(await wait.value) }
                    try child.reap()
                    return outcomes
                }

                fileprivate func cancelWaits(_ count: Int, for child: Child) async -> [Kernel.Event.Failure?] {
                    var waits: [Task<Kernel.Event.Failure?, Never>] = []
                    for _ in 0..<count { waits.append(started(child)) }
                    for wait in waits { wait.cancel() }
                    var outcomes: [Kernel.Event.Failure?] = []
                    for wait in waits { outcomes.append(await wait.value) }
                    return outcomes
                }

                private func started(_ child: Child) -> Task<Kernel.Event.Failure?, Never> {
                    Task.immediate { () async -> Kernel.Event.Failure? in
                        _ = self.executor
                        do throws(Kernel.Event.Failure) {
                            try await self.wait(exit: child.descriptor)
                            return nil
                        } catch {
                            return error
                        }
                    }
                }
            #endif
        }

        private final class Child: Sendable {
            let id: ISO.`9945`.Kernel.Process.ID
            #if os(Linux)
                let descriptor: Kernel.Descriptor
            #endif

            init() throws {
                let path: [UInt8] = Array("/bin/sleep".utf8) + [0]
                let duration: [UInt8] = Array("60".utf8) + [0]
                let spawned = try path.span.withUnsafeBufferPointer { path in
                    try duration.span.withUnsafeBufferPointer { duration throws(ISO.`9945`.Kernel.Process.Error) in
                        let argv: [UnsafePointer<UInt8>?] = unsafe [path.baseAddress, duration.baseAddress, nil]
                        let envp: [UnsafePointer<UInt8>?] = unsafe [nil]
                        return try unsafe argv.span.withUnsafeBufferPointer { argv throws(ISO.`9945`.Kernel.Process.Error) in
                            try unsafe envp.span.withUnsafeBufferPointer { envp throws(ISO.`9945`.Kernel.Process.Error) in
                                try unsafe ISO.`9945`.Kernel.Process.Spawn.spawn(
                                    path: path.baseAddress!,
                                    argv: argv.baseAddress!,
                                    envp: envp.baseAddress!
                                )
                            }
                        }
                    }
                }
                id = spawned
                #if os(Linux)
                    descriptor = Kernel.Descriptor(try Kernel.Process.Descriptor.create(pid: spawned))
                #endif
            }

            func end() throws(ISO.`9945`.Kernel.Process.Error) {
                try ISO.`9945`.Kernel.Process.Kill.kill(id, .kill)
            }

            func reap() throws(ISO.`9945`.Kernel.Process.Error) {
                _ = try ISO.`9945`.Kernel.Process.Wait.wait(.process(id))
            }
        }
    #endif
#endif
