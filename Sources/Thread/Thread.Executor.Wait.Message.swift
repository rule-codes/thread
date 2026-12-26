#if os(Windows)

    import Microsoft_Windows_32_Message

    extension Thread.Executor.Wait {

        final class Message: Sendable {
            private let event: Microsoft.Windows32.Kernel.Event
            private let takes: @Sendable (Microsoft.Windows32.Message) -> Bool
            private let work: @Sendable () -> Bool

            init(
                takes: @escaping @Sendable (Microsoft.Windows32.Message) -> Bool = { _ in false },
                idle: @escaping @Sendable () -> Bool = { false }
            ) {
                self.takes = takes
                self.work = idle
                do throws(Microsoft.Windows32.Kernel.Event.Error) {
                    self.event = try .init(reset: .automatic)
                } catch {
                    preconditionFailure("Thread.Executor message loop: no event to wake the message wait: \(error)")
                }
            }
        }
    }

    extension Thread.Executor.Wait.Message {

        func idle() -> Bool {
            work()
        }

        private static let burst = 64

        func signal() {
            do throws(Microsoft.Windows32.Kernel.Event.Error) {
                try event.signal()
            } catch {
                preconditionFailure("Thread.Executor message loop: the wake of the message wait failed: \(error)")
            }
        }

        func wait(until deadline: Clock.Continuous.Deadline) {
            let timeout = deadline.remaining(at: Clock.Continuous.now).map { $0 + .nanoseconds(999_999) }
            do throws(Microsoft.Windows32.Message.Error) {
                _ = try Microsoft.Windows32.Message.Queue.wait(on: event, timeout: timeout)
            } catch {
                preconditionFailure("Thread.Executor message loop: the wait for messages and jobs failed: \(error)")
            }
        }

        func pump() -> Pump {
            for _ in 0..<Self.burst {
                guard let message = Microsoft.Windows32.Message.Queue.take() else { return .emptied }
                if message.isQuit { return .quit(Int32(truncatingIfNeeded: message.word)) }
                if takes(message) { continue }
                message.translate()
                message.dispatch()
            }
            return .more
        }
    }

#endif
