#if Event && Completion
    import Kernel_Event
    import Buffer
    import Synchronization
    import Thread
    #if !os(Windows)

        import Thread_Event

        import Thread_Completion
        import Kernel
        import Memory
        import Span

        extension Kernel.Completion.Actor {

            func read(
                from fd: borrowing Kernel.Descriptor,
                into output: inout Span<Byte>.Output
            ) async throws(Kernel.Completion.Failure) -> Cardinal {
                guard output.freeCapacity > 0 else { return 0 }
                return try await unsafe output.withUnsafeMutableBufferPointer {
                    buffer,
                    initializedCount async throws(Kernel.Completion.Failure) -> Cardinal in
                    guard let base = buffer.baseAddress else {
                        preconditionFailure("an output span with free capacity has a base address")
                    }
                    let descriptor: Kernel.Descriptor
                    do throws(Kernel.Descriptor.Duplicate.Error) {
                        descriptor = try Kernel.Descriptor.Duplicate.duplicate(fd)
                    } catch {
                        throw Kernel.Completion.Failure(error)
                    }
                    let address = unsafe Memory.Address(base + initializedCount)
                    let length = Memory.Address.Count(UInt(buffer.count - initializedCount))
                    let count = try await submit(
                        .read(address: address, length: length, offset: nil),
                        descriptor: consume descriptor
                    ) { event throws(Kernel.Completion.Failure) in
                        if let error = event.result.failure { throw Kernel.Completion.Failure(error) }
                        guard let value = event.result.value else {
                            preconditionFailure("a completion without a failure carries a value")
                        }
                        return Int(value)
                    }
                    initializedCount += count
                    return Cardinal(UInt(count))
                }
            }

            func write(
                to fd: borrowing Kernel.Descriptor,
                from bytes: Span<Byte>
            ) async throws(Kernel.Completion.Failure) -> Cardinal {
                guard !bytes.isEmpty else { return 0 }
                return try await unsafe bytes.withUnsafeBufferPointer {
                    buffer async throws(Kernel.Completion.Failure) -> Cardinal in
                    guard let base = buffer.baseAddress else {
                        preconditionFailure("a span with elements has a base address")
                    }
                    let descriptor: Kernel.Descriptor
                    do throws(Kernel.Descriptor.Duplicate.Error) {
                        descriptor = try Kernel.Descriptor.Duplicate.duplicate(fd)
                    } catch {
                        throw Kernel.Completion.Failure(error)
                    }
                    let address = unsafe Memory.Address(base)
                    let length = Memory.Address.Count(UInt(buffer.count))
                    return try await submit(
                        .write(address: address, length: length, offset: nil),
                        descriptor: consume descriptor
                    ) { event throws(Kernel.Completion.Failure) in
                        if let error = event.result.failure { throw Kernel.Completion.Failure(error) }
                        guard let value = event.result.value else {
                            preconditionFailure("a completion without a failure carries a value")
                        }
                        return Cardinal(UInt(value))
                    }
                }
            }

            func close(_ fd: consuming Kernel.Descriptor) async {
                do throws(Kernel.Close.Error) {
                    try Kernel.Close.close(consume fd)
                } catch {

                }
            }

            func ready(
                from fd: borrowing Kernel.Descriptor,
                interest: Kernel.Event.Interest
            ) async throws(Kernel.Completion.Failure) {
                let descriptor: Kernel.Descriptor?
                do throws(Kernel.Descriptor.Duplicate.Error) {
                    descriptor = try Kernel.Descriptor.Duplicate.duplicate(fd)
                } catch {
                    throw Kernel.Completion.Failure(error)
                }

                _ = try await submit(
                    .readiness(events: interest),
                    descriptor: consume descriptor
                ) { event throws(Kernel.Completion.Failure) in
                    if let error = event.result.failure { throw Kernel.Completion.Failure(error) }
                }
            }
        }

    #endif
#endif
