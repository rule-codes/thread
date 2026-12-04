#if !os(Windows)

    public import Executor
    public import Kernel

    extension Executor.Wait.Event {

        public struct Source: ~Copyable {
            @usableFromInline
            internal var _source: Kernel.Event.Source

            public let wakeup: Kernel.Wakeup.Channel

            @inlinable
            public init(source: consuming Kernel.Event.Source) {
                self.wakeup = source.wakeup
                self._source = consume source
            }

            deinit {
                _source.close()
            }
        }
    }

    extension Executor.Wait.Event.Source {

        /// Waits for events until the deadline, and gives the number of events written to `buffer`.
        @inlinable
        public mutating func wait(
            deadline: Clock.Continuous.Deadline?,
            into buffer: inout [Kernel.Event]
        ) throws(Kernel.Event.Driver.Error) -> Cardinal {
            Cardinal(UInt(clamping: try _source.poll(deadline: deadline, into: &buffer)))
        }

        @available(*, deprecated, message: "rewrite: Int(clamping: wait(deadline: $0, into: &$1))")
        @_disfavoredOverload
        @inlinable
        public mutating func wait(
            deadline: Clock.Continuous.Deadline?,
            into buffer: inout [Kernel.Event]
        ) throws(Kernel.Event.Driver.Error) -> Int {
            try _source.poll(deadline: deadline, into: &buffer)
        }

        @inlinable
        public var source: Kernel.Event.Source {
            _read { yield _source }
            _modify { yield &_source }
        }
    }

#endif
