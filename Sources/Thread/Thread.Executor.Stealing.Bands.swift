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

    subscript(band: Executor.Job.Band) -> Element {
        _read {
            switch band {
            case .background: yield background
            case .utility: yield utility
            case .default: yield standard
            case .initiated: yield initiated
            case .interactive: yield interactive
            }
        }
        _modify {
            switch band {
            case .background: yield &background
            case .utility: yield &utility
            case .default: yield &standard
            case .initiated: yield &initiated
            case .interactive: yield &interactive
            }
        }
    }
}
