import Executor

extension Thread.Executor.Stealing {

    struct Bands<Element: ~Copyable>: ~Copyable {
        private var background: Element
        private var utility: Element
        private var standard: Element
        private var initiated: Element
        private var interactive: Element

        init(_ element: (Executor.Job.Band) -> Element) {
            self.background = element(.background)
            self.utility = element(.utility)
            self.standard = element(.default)
            self.initiated = element(.initiated)
            self.interactive = element(.interactive)
        }
    }
}

extension Thread.Executor.Stealing.Bands: Sendable where Element: Sendable & ~Copyable {}

extension Thread.Executor.Stealing.Bands where Element: ~Copyable {

    @inline(__always)
    func read<Value>(_ band: Executor.Job.Band, _ body: (borrowing Element) -> Value) -> Value {
        switch band {
        case .background: body(background)
        case .utility: body(utility)
        case .default: body(standard)
        case .initiated: body(initiated)
        case .interactive: body(interactive)
        }
    }

    @inline(__always)
    mutating func write<Value>(_ band: Executor.Job.Band, _ body: (inout Element) -> Value) -> Value {
        switch band {
        case .background: body(&background)
        case .utility: body(&utility)
        case .default: body(&standard)
        case .initiated: body(&initiated)
        case .interactive: body(&interactive)
        }
    }
}
