extension Kernel.Thread {

    // swift-linter:disable:next unchecked sendable without reason
    // REASON: _arrived and released are read and written only while sync is locked; target and sync are let.
    public final class Barrier: @unchecked Sendable {
        private var _arrived: Int = 0
        private let target: Int
        private var released: Bool = false
        private let sync = Synchronizer.Blocking<1>()

        public init(count: Kernel.Thread.Count) {
            precondition(count >= .one, "Barrier count must be at least 1")
            self.target = Int(clamping: count.cardinal)
        }

        @available(*, deprecated, message: "rewrite: Kernel.Thread.Barrier(count: Kernel.Thread.Count(UInt($0)))")
        @_disfavoredOverload
        public convenience init(count: some BinaryInteger) {
            precondition(count >= 1, "Barrier count must be at least 1")
            self.init(count: Kernel.Thread.Count(UInt(count)))
        }
    }
}

extension Kernel.Thread.Barrier {

    public func arrive(timeout: Swift.Duration = .seconds(5)) -> Bool {
        sync.lock()
        defer { sync.unlock() }

        _arrived += 1

        if _arrived >= target {
            released = true
            sync.broadcast(condition: .zero)
            return true
        }

        while !released {
            if !sync.wait(condition: .zero, timeout: timeout) {
                return false
            }
        }
        return true
    }

    public var arrived: Int {
        sync.synchronize { _arrived }
    }
}
