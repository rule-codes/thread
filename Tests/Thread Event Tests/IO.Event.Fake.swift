#if Event && Completion
    import Buffer
    import Memory
    import Thread
    #if !os(Windows)
        @_spi(Syscall) @_spi(Internal) import Kernel
        import Synchronization

        @_spi(Syscall) @testable import Thread_Event
        @_spi(Syscall) @testable import Thread_Completion

        extension POSIX.Kernel.Event {

            enum Fake {}
        }

        extension POSIX.Kernel.Event.Fake {

            static func make(controller: Controller) -> POSIX.Kernel.Event.Source {
                let fakeWakeup = POSIX.Kernel.Wakeup.Channel {
                    controller.state.withLock { $0.wakeupPending = true }
                }

                let driver = POSIX.Kernel.Event.Driver(
                    add: {
                        (
                            fd: borrowing POSIX.Kernel.Descriptor,
                            id: POSIX.Kernel.Event.ID,
                            interest: POSIX.Kernel.Event.Interest,
                            _: POSIX.Kernel.Event.Trigger
                        ) throws(POSIX.Kernel.Event.Driver.Error) in
                        try controller.add(fd: fd, id: id, interest: interest)
                    },
                    modify: {
                        (
                            fd: borrowing POSIX.Kernel.Descriptor,
                            id: POSIX.Kernel.Event.ID,
                            old: POSIX.Kernel.Event.Interest,
                            new: POSIX.Kernel.Event.Interest,
                            _: POSIX.Kernel.Event.Trigger
                        ) throws(POSIX.Kernel.Event.Driver.Error) in
                        try controller.modify(fd: fd, id: id, old: old, new: new)
                    },
                    remove: {
                        (
                            fd: borrowing POSIX.Kernel.Descriptor,
                            id: POSIX.Kernel.Event.ID,
                            _: POSIX.Kernel.Event.Interest
                        ) throws(POSIX.Kernel.Event.Driver.Error) in
                        try controller.remove(fd: fd, id: id)
                    },
                    arm: {
                        (
                            fd: borrowing POSIX.Kernel.Descriptor,
                            id: POSIX.Kernel.Event.ID,
                            interest: POSIX.Kernel.Event.Interest
                        ) throws(POSIX.Kernel.Event.Driver.Error) in
                        try controller.arm(fd: fd, id: id, interest: interest)
                    },
                    poll: {
                        (
                            _: Clock.Continuous.Deadline?,
                            output: inout [POSIX.Kernel.Event]
                        ) throws(POSIX.Kernel.Event.Driver.Error) -> Int in
                        try controller.poll(into: &output)
                    },
                    close: {
                        controller.close()
                    }
                )

                return POSIX.Kernel.Event.Source(driver: driver, wakeup: fakeWakeup)
            }
        }

        extension POSIX.Kernel.Event.Fake {

            final class Controller: @unchecked Sendable {
                let state: Mutex<State>

                init() {
                    self.state = Mutex(State())
                }
            }
        }

        extension POSIX.Kernel.Event.Fake.Controller {
            struct State {

                var registrations: [POSIX.Kernel.Event.ID: Registration] = [:]

                var pendingEvents: [POSIX.Kernel.Event] = []

                var wakeupPending: Bool = false

                var isShutdown: Bool = false

                var isClosed: Bool = false

                var nextPollError: POSIX.Kernel.Event.Driver.Error?

                var nextArmError: POSIX.Kernel.Event.Driver.Error?

                var armCount: Int = 0

                var driverCalls: Int = 0
            }

            struct Registration: Sendable, Equatable {
                let rawDescriptor: Int32
                var interest: POSIX.Kernel.Event.Interest
            }

            func registrations() -> [POSIX.Kernel.Event.ID: Registration] {
                state.withLock { $0.registrations }
            }

            func registration(for id: POSIX.Kernel.Event.ID) -> Registration? {
                state.withLock { $0.registrations[id] }
            }

            func isRegistered(_ id: POSIX.Kernel.Event.ID) -> Bool {
                registration(for: id) != nil
            }

            func pushEvent(_ event: POSIX.Kernel.Event) {
                state.withLock { $0.pendingEvents.append(event) }
            }

            func pushEvents(_ events: [POSIX.Kernel.Event]) {
                state.withLock { $0.pendingEvents.append(contentsOf: events) }
            }

            func simulateShutdown() {
                state.withLock { $0.isShutdown = true }
            }

            func failNextPoll(with error: POSIX.Kernel.Event.Driver.Error) {
                state.withLock { $0.nextPollError = error }
            }

            func failNextArm(with error: POSIX.Kernel.Event.Driver.Error) {
                state.withLock { $0.nextArmError = error }
            }

            func armCount() -> Int {
                state.withLock { $0.armCount }
            }

            func driverCalls() -> Int {
                state.withLock { $0.driverCalls }
            }

            func add(
                fd: borrowing POSIX.Kernel.Descriptor,
                id: POSIX.Kernel.Event.ID,
                interest: POSIX.Kernel.Event.Interest
            ) throws(POSIX.Kernel.Event.Driver.Error) {
                let rawFd = fd._rawValue
                var error: POSIX.Kernel.Event.Driver.Error?
                state.withLock { state in
                    state.driverCalls += 1
                    guard !state.isShutdown else {
                        error = .invalidDescriptor
                        return
                    }
                    state.registrations[id] = Registration(rawDescriptor: rawFd, interest: interest)
                }
                if let error { throw error }
            }

            func modify(
                fd: borrowing POSIX.Kernel.Descriptor,
                id: POSIX.Kernel.Event.ID,
                old: POSIX.Kernel.Event.Interest,
                new: POSIX.Kernel.Event.Interest
            ) throws(POSIX.Kernel.Event.Driver.Error) {
                var error: POSIX.Kernel.Event.Driver.Error?
                state.withLock { state in
                    state.driverCalls += 1
                    guard !state.isShutdown else {
                        error = .invalidDescriptor
                        return
                    }
                    guard state.registrations[id] != nil else {
                        error = .notRegistered
                        return
                    }
                    state.registrations[id]?.interest = new
                }
                if let error { throw error }
            }

            func remove(
                fd: borrowing POSIX.Kernel.Descriptor,
                id: POSIX.Kernel.Event.ID
            ) throws(POSIX.Kernel.Event.Driver.Error) {
                var error: POSIX.Kernel.Event.Driver.Error?
                state.withLock { state in
                    state.driverCalls += 1
                    guard !state.isShutdown else {
                        error = .invalidDescriptor
                        return
                    }
                    _ = state.registrations.removeValue(forKey: id)
                }
                if let error { throw error }
            }

            func arm(
                fd: borrowing POSIX.Kernel.Descriptor,
                id: POSIX.Kernel.Event.ID,
                interest: POSIX.Kernel.Event.Interest
            ) throws(POSIX.Kernel.Event.Driver.Error) {
                var error: POSIX.Kernel.Event.Driver.Error?
                state.withLock { state in
                    state.driverCalls += 1
                    state.armCount += 1
                    guard !state.isShutdown else {
                        error = .invalidDescriptor
                        return
                    }
                    guard state.registrations[id] != nil else {
                        error = .notRegistered
                        return
                    }
                    if let next = state.nextArmError {
                        state.nextArmError = nil
                        error = next
                    }
                }
                if let error { throw error }
            }

            func poll(into buffer: inout [POSIX.Kernel.Event]) throws(POSIX.Kernel.Event.Driver.Error) -> Int {
                var pollError: POSIX.Kernel.Event.Driver.Error?
                var idle = false
                let count = state.withLock { state -> Int in
                    if let error = state.nextPollError {
                        state.nextPollError = nil
                        pollError = error
                        return 0
                    }
                    if state.wakeupPending {
                        state.wakeupPending = false
                        return 0
                    }
                    let events = state.pendingEvents
                    state.pendingEvents = []
                    let count = min(events.count, buffer.count)
                    for i in 0..<count { buffer[i] = events[i] }
                    idle = count == 0
                    return count
                }
                if let pollError { throw pollError }
                if idle { POSIX.Kernel.Thread.sleep(.milliseconds(1)) }
                return count
            }

            func close() {
                state.withLock { $0.isClosed = true }
            }
        }

    #endif
#endif
