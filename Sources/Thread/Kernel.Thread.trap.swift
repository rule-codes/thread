#if !os(Windows)
    import Kernel_Thread

    extension Kernel.Thread {

        static func trap<Value: ~Copyable>(
            _ options: Spawn.Options,
            _ value: consuming sending Value,
            _ body: @escaping @Sendable (consuming Value) -> Void
        ) -> Handle {
            do throws(Error) {
                return try spawn(options, value, body)
            } catch {
                preconditionFailure(error.description)
            }
        }
    }
#endif
