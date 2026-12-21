import Kernel_Thread

extension Thread.Timeout {
    /// What measures a wait's limit.
    ///
    /// `continuous` is a timer on the continuous clock: one shared thread serves every wait, and a wait that ends early
    /// cancels its timer. `kernel` sleeps in the kernel on a thread of its own, which a process that freezes or moves its
    /// own clocks (an interposed `mach_absolute_time`) does not stop. It holds that thread for the whole limit, even
    /// when the wait ends early, so it is for such a process only.
    @frozen public enum Measure: Sendable, Equatable {
        case continuous
        case kernel
    }
}

extension Thread.Timeout.Measure {
    /// The arm of a wait of `limit`, or nil for the continuous clock's own timer. When no thread can be started the
    /// wait ends at once.
    func arm(_ limit: Swift.Duration) -> ((@escaping @Sendable () -> Void) -> @Sendable () -> Void)? {
        switch self {
        case .continuous:
            return nil

        case .kernel:
            return { fire in
                do throws(Kernel.Thread.Error) {
                    try Kernel.Thread.spawn {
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
