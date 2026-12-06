#if canImport(Dispatch)
    extension Executor {
        @available(*, deprecated, renamed: "Thread.Timeout")
        public typealias Timeout = Thread::Thread.Timeout
    }
#endif
