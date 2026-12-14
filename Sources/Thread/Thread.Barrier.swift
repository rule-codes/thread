public import Kernel_Thread

extension Thread {

    public final class Barrier: Sendable {
        // swift-linter:disable:next lock without reason
        // REASON: arrive(timeout:) parks the calling thread until the last party arrives, and only a blocking synchronizer's condition can park a thread; a Mutex has no condition to wait on. The value is the count of parties that arrived.
        private let state = Synchronizer.Owning<1, Int>(0)
        private let target: Int

        public init(count: POSIX.Kernel.Thread.Count) {
            precondition(count >= .one, "Barrier count must be at least 1")
            self.target = Int(clamping: count.cardinal)
        }
    }
}

extension Thread.Barrier {

    public func arrive(timeout: Swift.Duration = .seconds(5)) -> Bool {
        let target = self.target
        var counted = false
        var released = false
        let result = state.wait(until: .after(timeout, from: Clock.Continuous.now)) { arrived -> Bool? in
            if !counted {
                counted = true
                arrived += 1
                if arrived == target {
                    released = true
                }
            }
            return arrived >= target ? true : nil
        }
        if released {
            state.broadcast()
        }
        return result ?? false
    }

    public var arrived: Int {
        state.synchronize { $0 }
    }
}
