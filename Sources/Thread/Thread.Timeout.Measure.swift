import Kernel_Thread

extension Thread.Timeout {
    @frozen public enum Measure: Equatable {
        case continuous
        case kernel
    }
}

extension Thread.Timeout.Measure {
    func arm(
        _ limit: Swift.Duration,
        thread: Kernel.Thread.Spawn.Options = .init()
    ) -> ((@escaping @Sendable () -> Void) -> @Sendable () -> Void)? {
        switch self {
        case .continuous:
            return nil

        case .kernel:
            return { fire in
                do throws(Kernel.Thread.Error) {
                    try Kernel.Thread.spawn(thread) {
                        Kernel.Thread.sleep(limit)
                        fire()
                    }.detach()
                } catch {
                    fire()
                }
                return {}
            }
        }
    }
}
