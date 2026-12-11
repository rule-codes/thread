#if !os(Windows)

    extension Thread.Executor.Completion {

        @frozen public enum Outcome: Sendable {

            case `continue`

            case halt
        }
    }

#endif
