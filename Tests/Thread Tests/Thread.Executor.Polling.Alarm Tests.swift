#if !os(Windows)

    import Kernel_Event
    import Kernel_Test_Support
    import Standard_Library_Extensions_Test_Support
    import Testing

    @testable import Thread

    @Suite
    struct `Thread.Executor.Polling.Alarm Tests` {}

    extension `Thread.Executor.Polling.Alarm Tests` {

        private enum Call: Equatable {
            case arm(Clock.Continuous.Instant)
            case disarm
            case remove
        }

        private static func source(
            _ calls: Kernel.Thread.Test.Box<[Call]>,
            refuses: Kernel.Thread.Test.Box<Bool> = .init(false)
        ) -> Kernel.Event.Source {
            func log(_ call: Call) throws(Kernel.Event.Driver.Error) {
                calls.withLock { $0.append(call) }
                if refuses.withLock({ $0 }) { throw .notRegistered }
            }
            return Kernel.Event.Source(
                driver: Kernel.Event.Driver(
                    add: { _, _, _, _ in },
                    modify: { _, _, _, _, _ in },
                    remove: { _, _, _ in },
                    arm: { _, _, _ in },
                    poll: { _, _ in 0 },
                    close: {},
                    timer: Kernel.Event.Driver.Timer(
                        add: { _ in },
                        arm: { _, instant throws(Kernel.Event.Driver.Error) in try log(.arm(instant)) },
                        disarm: { _ throws(Kernel.Event.Driver.Error) in try log(.disarm) },
                        remove: { _ throws(Kernel.Event.Driver.Error) in try log(.remove) }
                    )
                ),
                wakeup: Kernel.Wakeup.Channel(signal: {})
            )
        }

        private static func job() -> UnownedJob? {
            let jobs = Kernel.Thread.Test.Box<[UnownedJob]>([])
            Task(executorPreference: Thread.Executor.Test.Hand { job in jobs.withLock { $0.append(job) } }) {}
            return jobs.withLock { $0.first }
        }

        private static func finish(_ schedules: inout Thread.Executor.Timed.Schedules) {
            let executor = Thread.Executor()
            schedules.flush { executor.enqueue($0) }
            executor.shutdown()
        }

        private static let near = Clock.Continuous.Instant(offset: .seconds(1_000_000_000))
        private static let far = Clock.Suspending.Instant(offset: .seconds(2_000_000_000))

        @Test
        func `a source without a timer waits until the earlier of the two clocks' jobs`() throws {
            let source = Thread.Executor.Polling.Test.syntheticSource()
            var alarm = Thread.Executor.Polling.Alarm(source: source)
            var schedules = Thread.Executor.Timed.Schedules(count: .init())
            #expect(alarm.deadline(for: schedules, on: source) == nil)

            schedules.schedule(try #require(Self.job()), at: .suspending(Self.far), tolerance: .zero)
            let suspending = try #require(alarm.deadline(for: schedules, on: source)?.instant)
            #expect(suspending > Self.near)

            schedules.schedule(try #require(Self.job()), at: .continuous(Self.near), tolerance: .zero)
            #expect(alarm.deadline(for: schedules, on: source) == .at(Self.near))
            Self.finish(&schedules)

            schedules.schedule(try #require(Self.job()), at: .continuous(Self.near), tolerance: .zero)
            #expect(alarm.deadline(for: schedules, on: source) == .at(Self.near))
            Self.finish(&schedules)
            source.close()
        }

        @Test
        func `a timer is armed once for the next job of the continuous clock and disarmed when it is gone`() throws {
            let calls = Kernel.Thread.Test.Box<[Call]>([])
            let source = Self.source(calls)
            var alarm = Thread.Executor.Polling.Alarm(source: source)
            var schedules = Thread.Executor.Timed.Schedules(count: .init())
            schedules.schedule(try #require(Self.job()), at: .continuous(Self.near), tolerance: .zero)
            #expect(alarm.deadline(for: schedules, on: source) == nil)
            #expect(alarm.deadline(for: schedules, on: source) == nil)
            #expect(calls.withLock { $0 } == [.arm(Self.near)])

            Self.finish(&schedules)
            schedules.schedule(try #require(Self.job()), at: .suspending(Self.far), tolerance: .zero)
            #expect(alarm.deadline(for: schedules, on: source)?.instant != nil)
            #expect(calls.withLock { $0 } == [.arm(Self.near), .disarm])
            Self.finish(&schedules)
            source.close()
        }

        @Test
        func `a poll takes over the time that its timer refuses, and the timer is asked again`() throws {
            let calls = Kernel.Thread.Test.Box<[Call]>([])
            let refuses = Kernel.Thread.Test.Box(true)
            let source = Self.source(calls, refuses: refuses)
            var alarm = Thread.Executor.Polling.Alarm(source: source)
            var schedules = Thread.Executor.Timed.Schedules(count: .init())
            schedules.schedule(try #require(Self.job()), at: .continuous(Self.near), tolerance: .zero)
            #expect(alarm.deadline(for: schedules, on: source) == .at(Self.near))
            refuses.withLock { $0 = false }
            #expect(alarm.deadline(for: schedules, on: source) == nil)
            #expect(calls.withLock { $0 } == [.arm(Self.near), .arm(Self.near)])
            Self.finish(&schedules)
            source.close()
        }

        @Test
        func `the timer's own event is taken out, the others keep their order, and the timer is armed again`() throws {
            let calls = Kernel.Thread.Test.Box<[Call]>([])
            let source = Self.source(calls)
            var alarm = Thread.Executor.Polling.Alarm(source: source)
            let timer = try #require(alarm.id)
            var schedules = Thread.Executor.Timed.Schedules(count: .init())
            schedules.schedule(try #require(Self.job()), at: .continuous(Self.near), tolerance: .zero)
            _ = alarm.deadline(for: schedules, on: source)

            let first = Kernel.Event(id: timer.map { $0 + 1 }, interest: .read)
            let second = Kernel.Event(id: timer.map { $0 + 2 }, interest: .write)
            var events = [first, second, .empty]
            #expect(alarm.remove(from: &events, count: 2) == 2)
            #expect(events == [first, second, .empty])
            _ = alarm.deadline(for: schedules, on: source)
            #expect(calls.withLock { $0 } == [.arm(Self.near)])

            events = [first, Kernel.Event(id: timer, interest: .timer), second]
            #expect(alarm.remove(from: &events, count: 3) == 2)
            #expect(Array(events.prefix(2)) == [first, second])
            _ = alarm.deadline(for: schedules, on: source)
            #expect(calls.withLock { $0 } == [.arm(Self.near), .arm(Self.near)])
            Self.finish(&schedules)
            source.close()
        }

        @Test(.hang)
        func `a polling executor gives its timer back once, also where the source refuses`() async {
            for refused in [false, true] {
                let calls = Kernel.Thread.Test.Box<[Call]>([])
                let executor = Thread.Executor.Polling(source: Self.source(calls, refuses: .init(refused))) { _ in .continue }
                #expect(await Task(executorPreference: executor) { 42 }.value == 42)
                executor.shutdown()
                #expect(calls.withLock { $0.filter { $0 == .remove }.count } == 1)
            }
        }
    }

#endif
