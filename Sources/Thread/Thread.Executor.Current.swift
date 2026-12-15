import Kernel_Thread

extension Thread.Executor {

    enum Current {}
}

extension Thread.Executor.Current {

    static let slot: Kernel.Thread.Local<AnyObject> = {
        do throws(Kernel.Thread.Error) {
            return try Kernel.Thread.Local<AnyObject>()
        } catch {
            preconditionFailure("Thread.Executor: no thread-local slot for the executor a thread runs: \(error)")
        }
    }()
}
