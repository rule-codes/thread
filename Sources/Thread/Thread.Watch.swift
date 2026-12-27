import Kernel_Thread

extension Thread {
    public final class Watch: Sendable {
        let latch: Latch

        public init(
            _ executor: some TaskExecutor,
            every interval: Swift.Duration,
            within limit: Swift.Duration,
            stalled: @escaping @Sendable (Swift.Duration) -> Void
        ) {
            let loop = Loop(executor: executor, interval: interval, limit: limit, stalled: stalled)
            self.latch = loop.latch
            Self.start(loop)
        }

        deinit {
            latch.end()
        }
    }
}

extension Thread.Watch {
    public func end() {
        latch.end()
    }
}

extension Thread.Watch {
    static func start<Watched: TaskExecutor>(_ loop: Loop<Watched>) {
        let handle = unsafe Kernel.Thread.trap(.init(), Ownership.Retained<Loop<Watched>>(loop)) { retained in
            retained.consume().run()
        }
        #if os(Windows)
            handle.detach()
        #else
            do throws(Kernel.Thread.Error) {
                try handle.detach()
            } catch {
            }
        #endif
    }
}
