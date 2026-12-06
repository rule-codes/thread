#if !os(Windows)

    extension Thread.Executor.Completion {

        public enum Outcome: Sendable {

            case `continue`

            case halt
        }
    }

#endif
