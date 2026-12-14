#if !(os(macOS) || os(iOS) || os(tvOS) || os(watchOS) || os(visionOS))
    @_spi(ExperimentalCustomExecutors) public import _Concurrency
    public import Thread

    extension Thread.Executor {

        public enum Factory {}
    }

    extension Thread.Executor.Factory {

        public static let stealing = Thread.Executor.Stealing()

        public static func install() {
            _createExecutors(factory: Self.self)
        }
    }

    @_spi(ExperimentalCustomExecutors) extension Thread.Executor.Factory: ExecutorFactory {

        public static var mainExecutor: any MainExecutor {
            Thread.Executor.Main.shared
        }

        public static var defaultExecutor: any TaskExecutor {
            stealing
        }
    }
#endif
