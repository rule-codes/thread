#if Event
    public import Kernel_Event
    #if !os(Windows)
        public import Either
        public import Async_Lifecycle

        extension Kernel.Event {

            public typealias Failure = Either<Async.Lifecycle.Error, Kernel.Event.Error>
        }

    #endif
#endif
