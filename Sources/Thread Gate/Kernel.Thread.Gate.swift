extension Kernel.Thread {

    // swift-linter:disable:next unchecked sendable without reason
    // REASON: _isOpen is read and written only while sync is locked; sync is a let.
    public final class Gate: @unchecked Sendable {
        private var _isOpen: Bool = false
        private let sync = Synchronizer.Blocking<1>()

        public init() {}
    }
}

extension Kernel.Thread.Gate {

    public func open() {
        let didOpen = sync.synchronize {
            guard !_isOpen else { return false }
            _isOpen = true
            return true
        }
        if didOpen {
            sync.broadcast(condition: Ordinal(UInt(0)))
        }
    }

    public func wait() {
        sync.lock()
        defer { sync.unlock() }
        while !_isOpen {
            sync.wait(condition: Ordinal(UInt(0)))
        }
    }

    public func wait(timeout: Swift.Duration) -> Bool {
        sync.lock()
        defer { sync.unlock() }
        while !_isOpen {
            if !sync.wait(condition: .zero, timeout: timeout) {
                return _isOpen
            }
        }
        return true
    }

    public var isOpen: Bool {
        sync.synchronize { _isOpen }
    }
}
