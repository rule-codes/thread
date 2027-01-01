#if Event && Completion
    import Kernel_Event
    import Buffer
    import Synchronization
    import Thread
    #if !os(Windows)
        @_spi(Syscall) import Kernel
        import Memory
        import Span
        import Standard_Library_Extensions_Test_Support
        import Testing

        @testable import Thread_Event
        @testable import Thread_Completion

        extension Kernel.Event.Actor {
            @Suite(

                .disabled(
                    if: Toolchain.hasTaggedMetadataSIGSEGV,
                    "catalog §A9: Kernel.Event.Actor() drives a real Kernel.Event.Driver whose registry is Dictionary<Kernel.Event.ID, Registration> (site 3, Kernel.Event.ID = Tagged<ISO.9945.Kernel.Event, UInt>); swift_getTypeByMangledName null-deref SIGSEGV on the first registry insert (register, via actor.register/io.write/read/ready) on compiler(<6.4). Fixed on Swift 6.4+. See rule-codes/Issues/swift-issue-tagged-dictionary-insert-metadata-crash."
                )
            )
            struct `Concurrent Ready` {}
        }

        extension Kernel.Event.Actor.`Concurrent Ready` {

            @Test(.hang)
            func `two concurrent awaits on the same registration ID`() async throws {
                let actor = try Kernel.Event.Actor()
                let io = IO.events(on: actor)

                let pipe = try Kernel.Pipe.pipe()
                try Kernel.File.Control.set(pipe.read, blocking: .disabled)
                try Kernel.File.Control.set(pipe.write, blocking: .disabled)

                let one = UnsafeMutableRawBufferPointer.allocate(byteCount: 1, alignment: 1)
                defer { unsafe one.deallocate() }
                unsafe one[0] = 0x42
                _ = unsafe try await io.write(
                    to: pipe.write,
                    from: UnsafeRawBufferPointer(one)
                )

                let registrationID = try await actor.register(Kernel.Descriptor.Duplicate.duplicate(pipe.read), interest: [.read, .write])

                async let first: Void = actor.wait(for: registrationID, interest: .read)
                async let second: Void = actor.wait(for: registrationID, interest: .read)
                try await first
                try await second
            }
        }

        extension Kernel.Event.Actor.`Concurrent Ready` {

            @Test(.hang)
            func `sequential io.ready calls on the same fd`() async throws {
                let actor = try Kernel.Event.Actor()
                let io = IO.events(on: actor)

                let pipe = try Kernel.Pipe.pipe()
                try Kernel.File.Control.set(pipe.read, blocking: .disabled)
                try Kernel.File.Control.set(pipe.write, blocking: .disabled)

                let one = UnsafeMutableRawBufferPointer.allocate(byteCount: 1, alignment: 1)
                defer { unsafe one.deallocate() }

                unsafe one[0] = 0x01
                _ = unsafe try await io.write(
                    to: pipe.write,
                    from: UnsafeRawBufferPointer(one)
                )
                try await io.ready(from: pipe.read, interest: .read)
                _ = unsafe try await io.read(
                    from: pipe.read,
                    into: one
                )

                unsafe one[0] = 0x02
                _ = unsafe try await io.write(
                    to: pipe.write,
                    from: UnsafeRawBufferPointer(one)
                )
                try await io.ready(from: pipe.read, interest: .read)
                _ = unsafe try await io.read(
                    from: pipe.read,
                    into: one
                )
            }
        }

    #endif
#endif
