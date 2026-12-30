import Kernel_Thread
import Synchronization

extension Thread.Executor {

    struct Handle: ~Copyable, Sendable {
        // SAFETY: a lock, because shutdown() and deinit are synchronous; whichever comes first takes the handle out.
        private let kept: Mutex<Kernel.Thread.Handle?>

        init() {
            self.kept = Mutex(nil)
        }
    }
}

extension Thread.Executor.Handle {

    func keep(_ handle: consuming Kernel.Thread.Handle) {
        var handle: Kernel.Thread.Handle? = consume handle
        kept.withLock { $0 = handle.take() }
    }

    func detach() {
        if let handle = kept.withLock({ $0.take() }) { Self.detach(handle) }
    }

    func join() {
        guard let handle = kept.withLock({ $0.take() }) else { return }
        guard !handle.isCurrent else { return Self.detach(handle) }
        do throws(Kernel.Thread.Error) {
            try handle.join()
        } catch {
        }
    }

    static func detach(_ handle: consuming Kernel.Thread.Handle) {
        #if os(Windows)
            handle.detach()
        #else
            do throws(Kernel.Thread.Error) {
                try handle.detach()
            } catch {
            }
        #endif
    }
}
