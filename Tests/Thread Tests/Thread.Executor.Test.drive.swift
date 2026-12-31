import Kernel_Thread
import Testing

@testable import Thread

extension Thread.Executor.Test {

    static func drive(_ run: () throws -> Void) {
        do throws(any Swift.Error) {
            try run()
        } catch {
            Issue.record("the executor refused to run: \(error)")
        }
    }

    static func spawn(_ run: @escaping @Sendable () throws -> Void) throws(Kernel.Thread.Error) -> Kernel.Thread.Handle {
        try Kernel.Thread.spawn { drive(run) }
    }
}
