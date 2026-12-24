extension Thread.Executor.Completion {

    @frozen public enum Outcome {

        case `continue`

        case halt
    }
}
