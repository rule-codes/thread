extension Kernel.Thread.Executor {

    /// Whether a job runs under a thread QoS override that matches its task priority.
    ///
    /// Only Apple platforms have the override. Elsewhere `.tracked` runs a job as `.ignored` does.
    public enum Priority: Sendable, Equatable {
        /// Each job runs under the QoS override of its task priority.
        case tracked
        /// Each job runs at the thread's own QoS.
        case ignored
    }
}
