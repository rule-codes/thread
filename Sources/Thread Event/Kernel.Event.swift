#if Event
    #if !os(Windows)
        public import Kernel_Event
        public import Either
        public import Async_Lifecycle

        extension Kernel.Event {

            public typealias Failure = Either<Async.Lifecycle.Error, Kernel.Event.Error>
        }

    #endif
#endif
