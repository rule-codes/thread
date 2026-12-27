#if Completion
    import Kernel_Completion
    import Dictionary
    import Hash_Table_Indexed
    import Thread

    extension Kernel.Completion.Actor.State {

        struct Table: ~Copyable {
            var entries: Registry = Registry()
            #if os(Linux)
                var series: Streams = Streams()
                var notices: Notices = Notices()
                var noticed: UInt = 0
            #endif
            weak var completion: Thread.Executor.Completion?
        }
    }

    extension Kernel.Completion.Actor.State.Table {

        // swift-format-ignore: UseShorthandTypeNames
        typealias Registry = Dictionary::Dictionary<  // swiftlint:disable:this syntactic_sugar
            Kernel.Completion.Token, Kernel.Completion.Entry
        >
    }

    #if os(Linux)
        extension Kernel.Completion.Actor.State.Table {

            // swift-format-ignore: UseShorthandTypeNames
            typealias Streams = Dictionary::Dictionary<  // swiftlint:disable:this syntactic_sugar
                Kernel.Completion.Token, Kernel.Completion.Actor.Series
            >

            // swift-format-ignore: UseShorthandTypeNames
            typealias Notices = Dictionary::Dictionary<  // swiftlint:disable:this syntactic_sugar
                Kernel.Completion.Token, Kernel.Completion.Actor.Notice
            >
        }

        extension Kernel.Completion.Actor.State.Table {

            mutating func note(_ event: Kernel.Completion.Event) -> Bool {
                guard notices.modify(forKey: event.token, { _ in }) != nil else { return false }
                let isNotice = event.flags.contains(.notice)
                if isNotice { noticed &+= 1 }
                if isNotice || !event.flags.contains(.more) {
                    if case .awaited(let waiter) = notices.remove(forKey: event.token) {
                        unsafe waiter.resume()
                    }
                }
                return isNotice
            }

            mutating func wait(
                notice token: Kernel.Completion.Token,
                _ waiter: UnsafeContinuation<Void, Never>
            ) {
                if notices.modify(forKey: token, { notice in unsafe notice = .awaited(waiter) }) == nil {
                    unsafe waiter.resume()
                }
            }
        }
    #endif
#endif
