import Kernel_Completion
import Kernel_Event
import Kernel_Test_Support
import Kernel_Thread
import Synchronization
import Testing

@testable import Thread

#if !os(Windows)

    struct `Thread.Executor.holding Tests` {}

    extension `Thread.Executor.holding Tests` {

        struct Moment {
            var signals = 0
            var taken = 0
            var sleeps = 0
            var armed = false
            var released = false
            var held: Bool?
        }

        actor Owner {
            nonisolated private let executor: any SerialExecutor

            init(_ executor: any SerialExecutor) {
                self.executor = executor
            }

            nonisolated var unownedExecutor: UnownedSerialExecutor {
                unsafe executor.asUnownedSerialExecutor()
            }

            private var touches = 0

            func touch() -> Int {
                touches += 1
                return touches
            }
        }

        static func sleep(_ moment: Kernel.Thread.Test.Harness<Moment>) {
            let target = moment.withLock { $0.taken } + 1
            moment.update { $0.sleeps += 1 }
            do {
                try moment.wait(until: { $0.signals >= target }, timeout: .seconds(1))
                moment.withLock { $0.taken = target }
            } catch {}
        }

        static func signal(_ moment: Kernel.Thread.Test.Harness<Moment>, alive: () -> Bool) {
            let armed = moment.withLock {
                defer { $0.armed = false }
                return $0.armed
            }
            moment.update { $0.signals += 1 }
            guard armed else { return }
            do {
                try moment.wait(until: { $0.released }, timeout: .seconds(10))
            } catch {}
            for _ in 0..<20 where alive() {
                do {
                    try moment.wait(until: { _ in false }, timeout: .milliseconds(1))
                } catch {}
            }
            let held = alive()
            moment.update { $0.held = held }
        }

        static func release(
            _ moment: Kernel.Thread.Test.Harness<Moment>,
            _ executor: () -> any SerialExecutor
        ) async throws {
            var owner: Owner? = Owner(executor())
            try moment.wait(until: { $0.sleeps > 0 }, timeout: .seconds(10))
            moment.withLock { $0.armed = true }
            let touches = await owner?.touch()
            #expect(touches == 1)
            owner = nil
            moment.update { $0.released = true }
            try moment.wait(until: { $0.held != nil }, timeout: .seconds(10))
        }
    }

    extension `Thread.Executor.holding Tests` {

        final class Life: Sendable {}

        struct Held {
            weak var loop: (any AnyObject & Sendable)?
            weak var executor: (any AnyObject & Sendable)?
        }

        final class Watched: Sendable {
            // SAFETY: a lock, not an actor: the wakeup of a loop asks synchronously whether the loop still lives.
            private let held = Mutex(Held())

            func watch(loop: any AnyObject & Sendable, executor: any AnyObject & Sendable) {
                held.withLock { $0 = Held(loop: loop, executor: executor) }
            }

            var isLooping: Bool { held.withLock { $0.loop != nil } }
            var isExecuting: Bool { held.withLock { $0.executor != nil } }
        }

        static func released(_ watched: Watched, _ moment: Kernel.Thread.Test.Harness<Moment>) -> Bool {
            for _ in 0..<10_000 where watched.isExecuting {
                do {
                    try moment.wait(until: { _ in false }, timeout: .milliseconds(1))
                } catch {}
            }
            return !watched.isExecuting
        }

        @Test
        func `a polling loop lives while an enqueue wakes it, though its job releases the executor`() async {
            await Thread.Executor.Test.Turn.exit.take()
            defer { Thread.Executor.Test.Turn.exit.give() }

            await #expect(processExitsWith: .success) {
                let moment = Kernel.Thread.Test.Harness(`Thread.Executor.holding Tests`.Moment())
                let watched = `Thread.Executor.holding Tests`.Watched()
                try await `Thread.Executor.holding Tests`.release(moment) {
                    let life = `Thread.Executor.holding Tests`.Life()
                    let source = Kernel.Event.Source(
                        driver: Kernel.Event.Driver(
                            add: { _, _, _, _ in },
                            modify: { _, _, _, _, _ in },
                            remove: { _, _, _ in },
                            arm: { _, _, _ in },
                            poll: { deadline, _ in
                                if deadline == nil { `Thread.Executor.holding Tests`.sleep(moment) }
                                return 0
                            },
                            close: { withExtendedLifetime(life) {} }
                        ),
                        wakeup: Kernel.Wakeup.Channel(signal: { `Thread.Executor.holding Tests`.signal(moment) { watched.isLooping } })
                    )
                    let executor = Thread.Executor.Polling(source: source) { _ in .continue }
                    watched.watch(loop: life, executor: executor)
                    return executor
                }
                #expect(`Thread.Executor.holding Tests`.released(watched, moment))
                #expect(moment.withLock { $0.held } == true)
            }
        }

        @Test
        func `a completion loop lives while an enqueue wakes it, though its job releases the executor`() async {
            await Thread.Executor.Test.Turn.exit.take()
            defer { Thread.Executor.Test.Turn.exit.give() }

            await #expect(processExitsWith: .success) {
                let moment = Kernel.Thread.Test.Harness(`Thread.Executor.holding Tests`.Moment())
                let watched = `Thread.Executor.holding Tests`.Watched()
                try await `Thread.Executor.holding Tests`.release(moment) {
                    let life = `Thread.Executor.holding Tests`.Life()
                    let kernel = Kernel.Completion(
                        driver: Kernel.Completion.Driver(
                            submit: { _, _ in },
                            flush: { .zero },
                            drain: { _ in .zero },
                            wait: { _, _ in
                                `Thread.Executor.holding Tests`.sleep(moment)
                                return .wakeup
                            },
                            close: { withExtendedLifetime(life) {} }
                        ),
                        wakeup: Kernel.Wakeup.Channel(signal: { `Thread.Executor.holding Tests`.signal(moment) { watched.isLooping } }),
                        notification: nil,
                        capabilities: .init()
                    )
                    let executor = Thread.Executor.Completion(kernel: kernel) { _ in .continue }
                    watched.watch(loop: life, executor: executor)
                    return executor
                }
                #expect(`Thread.Executor.holding Tests`.released(watched, moment))
                #expect(moment.withLock { $0.held } == true)
            }
        }
    }

#endif
