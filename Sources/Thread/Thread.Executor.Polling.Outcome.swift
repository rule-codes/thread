#if !os(Windows)

    extension Thread.Executor.Polling {

        @frozen public enum Outcome {

            case `continue`

            case rest

            case halt
        }
    }

#endif
