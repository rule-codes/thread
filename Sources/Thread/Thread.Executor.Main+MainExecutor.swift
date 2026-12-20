#if !(os(macOS) || os(iOS) || os(tvOS) || os(watchOS) || os(visionOS))
    @_spi(ExperimentalCustomExecutors) public import _Concurrency

    @_spi(ExperimentalCustomExecutors) extension Thread.Executor.Main: MainExecutor {

        public func runUntil(_ condition: () -> Bool) {
            run(until: condition)
        }
    }
#endif
