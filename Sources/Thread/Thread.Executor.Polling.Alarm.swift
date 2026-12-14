public import Kernel_Event

#if !os(Windows)

    extension Thread.Executor.Polling {

        struct Alarm {
            let id: POSIX.Kernel.Event.ID?
            var armed: Clock.Continuous.Instant?

            init(source: borrowing POSIX.Kernel.Event.Source) {
                do throws(POSIX.Kernel.Event.Driver.Error) {
                    self.id = try source.timer()
                } catch {
                    self.id = nil
                }
                self.armed = nil
            }
        }
    }

    extension Thread.Executor.Polling.Alarm {

        mutating func deadline(
            for schedules: borrowing Thread.Executor.Timed.Schedules,
            on source: borrowing POSIX.Kernel.Event.Source
        ) -> Clock.Continuous.Deadline? {
            let continuous = schedules.continuousWake
            let suspending = schedules.suspendingWake
            guard let id else {
                switch (continuous, suspending) {
                case (nil, nil): return nil
                case (let one?, nil), (nil, let one?): return .at(one)
                case (let one?, let other?): return .at(min(one, other))
                }
            }
            if continuous != armed {
                do throws(POSIX.Kernel.Event.Driver.Error) {
                    if let continuous {
                        try source.arm(id: id, at: continuous)
                    } else {
                        try source.disarm(id: id)
                    }
                    armed = continuous
                } catch {
                    armed = nil
                    return .at(min(continuous ?? Clock.Continuous.now, suspending ?? Clock.Continuous.now))
                }
            }
            return suspending.map { .at($0) }
        }

        mutating func remove(from events: inout [POSIX.Kernel.Event], count: Cardinal) -> Cardinal {
            guard let id else { return count }
            var kept = 0
            for position in 0..<Int(clamping: count) where events[position].id != id {
                events[kept] = events[position]
                kept += 1
            }
            if kept != Int(clamping: count) { armed = nil }
            return Cardinal(UInt(kept))
        }

        func remove(from source: borrowing POSIX.Kernel.Event.Source) {
            guard let id else { return }
            do throws(POSIX.Kernel.Event.Driver.Error) {
                try source.deregister(id: id)
            } catch {
            }
        }
    }

#endif
