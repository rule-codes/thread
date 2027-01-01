import Standard_Library_Extensions_Test_Support
import Testing
import Thread

@Suite(.hang)
struct `Thread.String Tests` {
    @Test
    func `String in a file that imports Thread is Swift.String`() {
        func accept(_ s: String) -> Swift.String { s }
        #expect(accept("thread") == "thread")
    }
}
