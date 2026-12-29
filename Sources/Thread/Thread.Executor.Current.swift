import Kernel_Thread

extension Thread.Executor {

    enum Current {}
}

extension Thread.Executor.Current {

    static let slot: Kernel.Thread.Local<AnyObject> = local()

    static func local<Payload: AnyObject>() -> Kernel.Thread.Local<Payload> {
        do throws(Kernel.Thread.Error) {
            return try Kernel.Thread.Local<Payload>()
        } catch {
            preconditionFailure("Thread.Executor: no thread-local slot for the executor a thread runs: \(error)")
        }
    }
}
