#if !(os(macOS) || os(iOS) || os(tvOS) || os(watchOS) || os(visionOS))
    @_spi(ExperimentalScheduling) public import _Concurrency

    @_spi(ExperimentalScheduling) extension Thread.Executor.Completion: SchedulingExecutor {}
#endif
