extension Kernel.Thread {
    @available(*, deprecated, renamed: "Thread.Actor")
    public typealias Actor = Thread::Thread.Actor

    @available(*, deprecated, renamed: "Thread.Executor")
    public typealias Executor = Thread::Thread.Executor

    @available(*, deprecated, renamed: "Thread.Pool")
    public typealias Pool = Thread::Thread.Pool
}
