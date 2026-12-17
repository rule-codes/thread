import Kernel_Event
#if Event
    #if !os(Windows)
        @_spi(Syscall) import Kernel

        extension Kernel.Event.Actor {

            static let survives: Void = {
                do throws(Kernel.Signal.Error) {
                    guard case .default = unsafe try Kernel.Signal.Action.get(signal: .pipe).handler else { return }
                    unsafe try Kernel.Signal.Action.set(
                        signal: .pipe,
                        Kernel.Signal.Action.Configuration(handler: .custom { _ in }, flags: .restart)
                    )
                } catch {
                }
            }()
        }
    #endif
#endif
