public import Kernel_Thread
import Synchronization

extension Thread {

    @frozen public struct Worker: ~Copyable, Sendable {

        private var handle: POSIX.Kernel.Thread.Handle

        private let token: Token

        private init(handle: consuming POSIX.Kernel.Thread.Handle, token: Token) {
            self.handle = handle
            self.token = token
        }
    }
}

extension Thread.Worker {

    public static func start(
        _ body: @escaping @Sendable (Token) -> Void
    ) throws(POSIX.Kernel.Thread.Error) -> Self {
        let token = Token()

        let handle = try POSIX.Kernel.Thread.spawn {
            body(token)
        }

        return Self(handle: handle, token: token)
    }
}

extension Thread.Worker {

    public func stop() {
        token.stop()
    }

    public var isStopping: Bool {
        token.shouldStop
    }

    public consuming func join() throws(POSIX.Kernel.Thread.Error) {
        precondition(
            handle.isCurrent == false,
            "Thread.Worker.join() called from the worker's own thread - this would deadlock"
        )
        try handle.join()
    }
}
