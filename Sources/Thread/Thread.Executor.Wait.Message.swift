#if os(Windows)

    import Microsoft_Windows_32_Message

    extension Thread.Executor.Wait {

        final class Message: Sendable {
            private let event: Microsoft.Windows32.Kernel.Event

            init() {
                do throws(Microsoft.Windows32.Kernel.Event.Error) {
                    self.event = try .init(reset: .automatic)
                } catch {
                    preconditionFailure("Thread.Executor.Main: no event to wake the message wait: \(error)")
                }
            }
        }
    }

    extension Thread.Executor.Wait.Message {

        private static let burst = 64

        func signal() {
            do throws(Microsoft.Windows32.Kernel.Event.Error) {
                try event.signal()
            } catch {
                preconditionFailure("Thread.Executor.Main: the wake of the message wait failed: \(error)")
            }
        }

        func wait(until deadline: Clock.Continuous.Deadline) {
            let timeout = deadline.remaining(at: Clock.Continuous.now).map { $0 + .nanoseconds(999_999) }
            do throws(Microsoft.Windows32.Message.Error) {
                _ = try Microsoft.Windows32.Message.Queue.wait(on: event, timeout: timeout)
            } catch {
                preconditionFailure("Thread.Executor.Main: the wait for messages and jobs failed: \(error)")
            }
        }

        func pump() -> Bool {
            for _ in 0..<Self.burst {
                guard let message = Microsoft.Windows32.Message.Queue.take() else { return false }
                if message.isQuit { return true }
                message.translate()
                message.dispatch()
            }
            return false
        }
    }

#endif
