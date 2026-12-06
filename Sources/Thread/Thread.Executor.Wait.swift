extension Thread.Executor {
    /// How an executor's thread waits for work: on a condition variable, or on the kernel's events.
    public enum Wait {}
}

extension Thread.Executor.Wait {
    /// Waits on the kernel's events.
    public enum Event {}
}
