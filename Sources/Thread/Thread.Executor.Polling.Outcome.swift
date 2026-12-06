#if !os(Windows)

    extension Thread.Executor.Polling {

        public enum Outcome: Sendable {

            case `continue`

            case halt
        }
    }

#endif
