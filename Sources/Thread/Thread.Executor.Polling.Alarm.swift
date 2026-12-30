#if !os(Windows)

    public import Kernel_Event

    extension Thread.Executor.Polling {

        struct Alarm {
            let id: Kernel.Event.ID?
            var armed: Clock.Continuous.Instant?

            init(source: borrowing Kernel.Event.Source) {
                do throws(Kernel.Event.Driver.Error) {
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
            on source: borrowing Kernel.Event.Source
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
                do throws(Kernel.Event.Driver.Error) {
                    if let continuous {
                        try source.arm(id: id, at: continuous)
                    } else {
                        try source.disarm(id: id)
                    }
                    armed = continuous
                } catch {
                    armed = nil
                    switch (continuous, suspending) {
                    case (let one?, let other?): return .at(min(one, other))
                    case (let one?, nil), (nil, let one?): return .at(min(one, Clock.Continuous.now))
                    case (nil, nil): return .at(Clock.Continuous.now)
                    }
                }
            }
            return suspending.map { .at($0) }
        }

        mutating func remove(from events: inout [Kernel.Event], count: Cardinal) -> Cardinal {
            guard let id else { return count }
            let count = min(Int(clamping: count), events.count)
            var kept = 0
            for position in 0..<count where events[position].id != id {
                events[kept] = events[position]
                kept += 1
            }
            if kept != count { armed = nil }
            return Cardinal(UInt(kept))
        }

        func remove(from source: borrowing Kernel.Event.Source) {
            guard let id else { return }
            do throws(Kernel.Event.Driver.Error) {
                try source.deregister(id: id)
            } catch {
            }
        }
    }

#endif
