#if !os(Windows)

    extension Thread.Executor.Polling {

        @frozen public enum Outcome: Sendable {

            case `continue`

            case rest

            case halt
        }
    }

#endif
