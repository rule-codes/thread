#if !os(Windows)

    public import Kernel_Event

    extension Thread.Executor.Wait.Event {

        @frozen public struct Source: ~Copyable {
            @usableFromInline
            internal var _source: POSIX.Kernel.Event.Source

            public let wakeup: POSIX.Kernel.Wakeup.Channel

            @inlinable
            public init(source: consuming POSIX.Kernel.Event.Source) {
                self.wakeup = source.wakeup
                self._source = consume source
            }

            deinit {
                _source.close()
            }
        }
    }

    extension Thread.Executor.Wait.Event.Source {

        @inlinable
        public mutating func wait(
            deadline: Clock.Continuous.Deadline?,
            into buffer: inout [POSIX.Kernel.Event]
        ) throws(POSIX.Kernel.Event.Driver.Error) -> Cardinal {
            try _source.poll(deadline: deadline, into: &buffer)
        }

        @inlinable
        public var source: POSIX.Kernel.Event.Source {
            _read { yield _source }
            _modify { yield &_source }
        }
    }

#endif
