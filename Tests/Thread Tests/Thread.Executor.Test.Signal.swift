@testable import Thread

extension Thread.Executor.Test {

    struct Signal: Sendable {
        private let stream: AsyncStream<Void>
        private let continuation: AsyncStream<Void>.Continuation

        init() {
            (stream, continuation) = AsyncStream<Void>.makeStream()
        }
    }
}

extension Thread.Executor.Test.Signal {
    func send() {
        continuation.finish()
    }

    func wait() async {
        for await _ in stream {}
    }
}
