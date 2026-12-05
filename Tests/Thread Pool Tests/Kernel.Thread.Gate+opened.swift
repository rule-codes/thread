import Thread_Gate

extension Kernel.Thread.Gate {
    func opened(within timeout: Swift.Duration) async -> Bool {
        let deadline = ContinuousClock.now.advanced(by: timeout)
        while !isOpen {
            guard ContinuousClock.now < deadline else { return false }
            do {
                try await Task.sleep(for: .milliseconds(1))
            } catch {
                return false
            }
        }
        return true
    }
}
