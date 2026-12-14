#if !(os(macOS) || os(iOS) || os(tvOS) || os(watchOS) || os(visionOS))
    @_spi(ExperimentalCustomExecutors) public import _Concurrency

    @_spi(ExperimentalCustomExecutors) extension Thread.Executor.Main: MainExecutor {

        // swift-linter:disable:next compound identifier
        // REASON: witness of RunLoopExecutor.runUntil(_:), a requirement of the standard library.
        public func runUntil(_ condition: () -> Bool) {
            run(until: condition)
        }
    }
#endif
