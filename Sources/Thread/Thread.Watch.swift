import Kernel_Thread

extension Thread {
    public final class Watch: Sendable {
        let ended: Thread.Gate

        public init(
            _ executor: some TaskExecutor,
            every interval: Swift.Duration,
            within limit: Swift.Duration,
            stalled: @escaping @Sendable (Swift.Duration) -> Void
        ) {
            let loop = Loop(executor: executor, interval: interval, limit: limit, stalled: stalled)
            self.ended = loop.ended
            Self.start(loop)
        }

        deinit {
            ended.open()
        }
    }
}

extension Thread.Watch {
    public func end() {
        ended.open()
    }
}

extension Thread.Watch {
    static func start<Watched: TaskExecutor>(_ loop: Loop<Watched>) {
        let handle = unsafe Kernel.Thread.trap(Ownership.Retained<Loop<Watched>>(loop)) { retained in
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
