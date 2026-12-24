extension Thread.Executor {

    // SAFETY: the job an enqueue publishes may run on the executor's thread and release the last reference to the executor before that enqueue has woken the thread, so the enqueuer holds what the wake touches. The retain is balanced on every path, and an unmanaged one is not removed by the optimizer.
    static func holding<Held: AnyObject, Value>(_ held: Held, _ body: () -> Value) -> Value {
        let retained = unsafe Unmanaged.passRetained(held)
        defer { unsafe retained.release() }
        return body()
    }
}
