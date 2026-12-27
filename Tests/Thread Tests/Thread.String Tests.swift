import Testing
import Thread

@Suite(.timeLimit(.minutes(1)))
struct `Thread.String Tests` {
    @Test
    func `String in a file that imports Thread is Swift.String`() {
        func accept(_ s: String) -> Swift.String { s }
        #expect(accept("thread") == "thread")
    }
}
