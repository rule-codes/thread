import Synchronization

@testable import Thread

extension Thread.Executor.Test {

    final class Queued<Base: _Concurrency.Executor>: _Concurrency.Executor {
        let base: Base
        private let returned = Atomic<Int>(0)
        let changes = Thread.Executor.Test.Changes()

        init(_ base: Base) {
            self.base = base
        }
    }
}

extension Thread.Executor.Test.Queued {

    var count: Int { returned.load(ordering: .acquiring) }

    func enqueue(_ job: consuming ExecutorJob) {
        let unowned = UnownedJob(job)
        Thread.Executor.holding(self) {
            base.enqueue(ExecutorJob(unowned))
            returned.wrappingAdd(1, ordering: .releasing)
            changes.changed()
        }
    }
}

extension Thread.Executor.Test.Queued: SerialExecutor where Base: SerialExecutor {}

extension Thread.Executor.Test.Queued: TaskExecutor where Base: TaskExecutor {}
