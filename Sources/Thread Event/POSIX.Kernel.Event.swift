#if Event
    #if !os(Windows)
        public import Either
        public import Async_Lifecycle

        extension POSIX.Kernel.Event {

            public typealias Failure = Either<Async.Lifecycle.Error, POSIX.Kernel.Event.Error>
        }

    #endif
#endif
