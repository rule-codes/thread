#if !(os(macOS) || os(iOS) || os(tvOS) || os(watchOS) || os(visionOS) || os(Windows))
    @_spi(ExperimentalScheduling) public import _Concurrency

    @_spi(ExperimentalScheduling) extension Thread.Executor.Completion: SchedulingExecutor {}
#endif
