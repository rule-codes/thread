@testable import Thread

extension Thread.Executor.Test {

    enum Descent {}
}

extension Thread.Executor.Test.Descent {

    static func descend(_ bytes: UInt) -> Int {
        descend(bytes, from: nil)
    }

    @inline(never)
    private static func descend(_ bytes: UInt, from start: UInt?) -> Int {
        var frame = InlineArray<128, Int>(repeating: 1)
        let here = withUnsafeMutablePointer(to: &frame) { UInt(bitPattern: $0) }
        let start = start ?? here
        guard start - here < bytes else { return 0 }
        return descend(bytes, from: start) + frame[0]
    }
}
